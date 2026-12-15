#include "appwindow_titlebar_bridge.h"

#include <Windows.h>
#include <roapi.h>
#include <MddBootstrap.h>
#include <WindowsAppSDK-VersionInfo.h>

#include <mutex>
#include <cstring>
#include <iomanip>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

#include <winrt/Microsoft.UI.h>
#include <winrt/Microsoft.UI.Windowing.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Graphics.h>
#include <winrt/Windows.UI.h>

namespace {

struct BridgeContext {
    std::mutex mutex;
    std::wstring last_error;
    HWND hwnd = nullptr;
    winrt::Microsoft::UI::Windowing::AppWindow app_window{nullptr};
    winrt::Microsoft::UI::Windowing::AppWindowTitleBar title_bar{nullptr};
    // GUI-thread-only state used by bridge_wndproc / flush_pending_windowpos (never lock mutex there).
    WNDPROC prev_wndproc = nullptr;
    WNDPROC appwin_wndproc = nullptr;
    HWND caption_hwnd = nullptr;
    UINT last_dpi = 96;
    bool was_zoomed = false;
    bool was_iconic = false;
    bool wndproc_hooked = false;
    bool in_size_move = false;
    bool pending_pos_flush = false;
    bool flush_timer_armed = false;
    bool reentering_flush = false;
    bool force_forward_pos_once = false;
};

constexpr wchar_t kBridgePropName[] = L"ArcaeaNap.AwtbBridgeContext";
constexpr wchar_t kPassthroughProcPropName[] = L"ArcaeaNap.AwtbPassthroughProc";
constexpr UINT_PTR kFlushTimerId = 0xA7B1;
constexpr UINT kFlushDelayMs = 120;

std::mutex g_init_mutex;
bool g_bootstrap_initialized = false;
bool g_apartment_initialized = false;
std::wstring g_last_attach_error;

void set_attach_error(std::wstring message) {
    g_last_attach_error = std::move(message);
}

void set_attach_error(HRESULT error, const wchar_t* operation) {
    std::wostringstream message;
    message << operation << L" failed (HRESULT 0x"
            << std::uppercase << std::hex << std::setw(8) << std::setfill(L'0')
            << static_cast<unsigned int>(error) << L").";
    set_attach_error(message.str());
}

void set_error(BridgeContext* ctx, std::wstring message) {
    if (ctx) ctx->last_error = std::move(message);
}

void set_error(BridgeContext* ctx, HRESULT error, const wchar_t* operation) {
    std::wostringstream message;
    message << operation << L" failed (HRESULT 0x"
            << std::uppercase << std::hex << std::setw(8) << std::setfill(L'0')
            << static_cast<unsigned int>(error) << L").";
    set_error(ctx, message.str());
}

void check_operation(BridgeContext* ctx, HRESULT result, const wchar_t* operation) {
    if (FAILED(result)) {
        if (ctx) set_error(ctx, result, operation);
        else set_attach_error(result, operation);
        throw std::runtime_error("Native bridge operation failed");
    }
}

void check_win32_operation(BridgeContext* ctx, BOOL result, const wchar_t* operation) {
    if (!result) {
        if (ctx) set_error(ctx, HRESULT_FROM_WIN32(GetLastError()), operation);
        else set_attach_error(HRESULT_FROM_WIN32(GetLastError()), operation);
        throw std::runtime_error("Native bridge operation failed");
    }
}

void run_operation(BridgeContext* ctx, const wchar_t* operation, const auto& callback) {
    try {
        callback();
    } catch (const winrt::hresult_error& error) {
        if (ctx) set_error(ctx, error.code(), operation);
        else set_attach_error(error.code(), operation);
        throw std::runtime_error("Native bridge operation failed");
    }
}

HRESULT get_window_id(HWND hwnd, winrt::Microsoft::UI::WindowId* window_id) {
    using GetWindowIdFromWindow = HRESULT(STDAPICALLTYPE*)(HWND, winrt::Microsoft::UI::WindowId*);

    auto framework_udk = GetModuleHandleW(L"Microsoft.Internal.FrameworkUdk.dll");
    if (!framework_udk) {
        framework_udk = LoadLibraryW(L"Microsoft.Internal.FrameworkUdk.dll");
    }
    if (!framework_udk) {
        return HRESULT_FROM_WIN32(GetLastError());
    }

    auto function = reinterpret_cast<GetWindowIdFromWindow>(
        GetProcAddress(framework_udk, "Windowing_GetWindowIdFromWindow"));
    if (!function) {
        return HRESULT_FROM_WIN32(GetLastError());
    }
    return function(hwnd, window_id);
}

bool refresh_metrics(BridgeContext* ctx) {
    if (!ctx->title_bar) {
        set_error(ctx, L"AppWindowTitleBar has not been initialized.");
        return false;
    }
    return true;
}

HWND resolve_caption_hwnd(BridgeContext* ctx) {
    if (!ctx || !ctx->hwnd) return nullptr;
    if (ctx->caption_hwnd && IsWindow(ctx->caption_hwnd)) {
        return ctx->caption_hwnd;
    }
    ctx->caption_hwnd = FindWindowExW(ctx->hwnd, nullptr, L"ReunionWindowingCaptionControls", nullptr);
    return ctx->caption_hwnd;
}

void flush_pending_windowpos(BridgeContext* ctx) {
    if (!ctx || !ctx->pending_pos_flush || ctx->reentering_flush) return;
    if (ctx->flush_timer_armed && ctx->hwnd && IsWindow(ctx->hwnd)) {
        KillTimer(ctx->hwnd, kFlushTimerId);
    }
    ctx->flush_timer_armed = false;
    ctx->pending_pos_flush = false;
    if (!ctx->hwnd || !IsWindow(ctx->hwnd) || !ctx->appwin_wndproc) return;

    RECT wrc{};
    if (!GetWindowRect(ctx->hwnd, &wrc)) return;

    WINDOWPOS wp{};
    wp.hwnd = ctx->hwnd;
    wp.hwndInsertAfter = nullptr;
    wp.x = wrc.left;
    wp.y = wrc.top;
    wp.cx = wrc.right - wrc.left;
    wp.cy = wrc.bottom - wrc.top;
    wp.flags = SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOOWNERZORDER;

    ctx->reentering_flush = true;
    CallWindowProcW(ctx->appwin_wndproc, ctx->hwnd, WM_WINDOWPOSCHANGED, 0, reinterpret_cast<LPARAM>(&wp));
    ctx->reentering_flush = false;
}

void maybe_flush_before_api(BridgeContext* ctx, bool allow_during_size_move = false) {
    if (!ctx || !ctx->hwnd) return;
    if (GetCurrentThreadId() == GetWindowThreadProcessId(ctx->hwnd, nullptr) &&
        ctx->pending_pos_flush && (allow_during_size_move || !ctx->in_size_move)) {
        flush_pending_windowpos(ctx);
    }
}

LRESULT CALLBACK bridge_wndproc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam);

void unhook_wndproc(BridgeContext* ctx) {
    if (!ctx || !ctx->wndproc_hooked) return;
    ctx->wndproc_hooked = false;
    if (ctx->hwnd && IsWindow(ctx->hwnd)) {
        if (ctx->flush_timer_armed) {
            KillTimer(ctx->hwnd, kFlushTimerId);
            ctx->flush_timer_armed = false;
        }
        const auto current_proc = GetWindowLongPtrW(ctx->hwnd, GWLP_WNDPROC);
        if (current_proc == reinterpret_cast<LONG_PTR>(&bridge_wndproc) && ctx->appwin_wndproc != nullptr) {
            SetWindowLongPtrW(ctx->hwnd, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(ctx->appwin_wndproc));
            RemovePropW(ctx->hwnd, kPassthroughProcPropName);
        } else if (ctx->appwin_wndproc != nullptr) {
            // An outer subclass sits above bridge_wndproc: keep appwin_wndproc in a lightweight
            // property so bridge_wndproc still forwards messages after ctx is freed.
            SetPropW(ctx->hwnd, kPassthroughProcPropName, reinterpret_cast<HANDLE>(ctx->appwin_wndproc));
        }
        RemovePropW(ctx->hwnd, kBridgePropName);
    } else {
        ctx->flush_timer_armed = false;
    }
    ctx->pending_pos_flush = false;
    ctx->in_size_move = false;
    ctx->force_forward_pos_once = false;
}

LRESULT CALLBACK bridge_wndproc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    auto* ctx = static_cast<BridgeContext*>(GetPropW(hwnd, kBridgePropName));
    if (!ctx || !ctx->appwin_wndproc) {
        const auto next = reinterpret_cast<WNDPROC>(GetPropW(hwnd, kPassthroughProcPropName));
        if (msg == WM_NCDESTROY && next != nullptr) {
            RemovePropW(hwnd, kPassthroughProcPropName);
        }
        if (next && next != &bridge_wndproc) {
            return CallWindowProcW(next, hwnd, msg, wParam, lParam);
        }
        return DefWindowProcW(hwnd, msg, wParam, lParam);
    }

    switch (msg) {
        case WM_NCDESTROY: {
            WNDPROC next = ctx->appwin_wndproc;
            unhook_wndproc(ctx);
            return CallWindowProcW(next, hwnd, msg, wParam, lParam);
        }
        case WM_ENTERSIZEMOVE: {
            ctx->in_size_move = true;
            return CallWindowProcW(ctx->appwin_wndproc, hwnd, msg, wParam, lParam);
        }
        case WM_EXITSIZEMOVE: {
            ctx->in_size_move = false;
            flush_pending_windowpos(ctx);
            return CallWindowProcW(ctx->appwin_wndproc, hwnd, msg, wParam, lParam);
        }
        case WM_TIMER: {
            if (wParam == kFlushTimerId) {
                KillTimer(hwnd, kFlushTimerId);
                ctx->flush_timer_armed = false;
                flush_pending_windowpos(ctx);
                return 0;
            }
            break;
        }
        case WM_DPICHANGED: {
            ctx->last_dpi = HIWORD(wParam);
            ctx->caption_hwnd = nullptr;
            ctx->force_forward_pos_once = true;
            if (ctx->flush_timer_armed) {
                KillTimer(hwnd, kFlushTimerId);
                ctx->flush_timer_armed = false;
            }
            ctx->pending_pos_flush = false;
            return CallWindowProcW(ctx->appwin_wndproc, hwnd, msg, wParam, lParam);
        }
        case WM_WINDOWPOSCHANGED: {
            if (!ctx->reentering_flush && lParam != 0) {
                const auto* wpos = reinterpret_cast<const WINDOWPOS*>(lParam);
                const bool zoomed = IsZoomed(hwnd) != FALSE;
                const bool iconic = IsIconic(hwnd) != FALSE;
                const UINT dpi_raw = GetDpiForWindow(hwnd);
                const UINT dpi = dpi_raw > 0 ? dpi_raw : ctx->last_dpi;
                const bool state_changed =
                    (zoomed != ctx->was_zoomed) || (iconic != ctx->was_iconic) || (dpi != ctx->last_dpi);
                // Only a drag/keyboard resize (modal size-move loop) is coalesced: it delivers a burst of
                // size changes and flushes on WM_EXITSIZEMOVE. A one-off change (snap, programmatic
                // resize) goes straight to AppWindow so the caption/drag regions never lag behind it.
                const bool bypass_excluded =
                    !ctx->in_size_move || ctx->force_forward_pos_once || state_changed || zoomed || iconic ||
                    !IsWindowVisible(hwnd) ||
                    (wpos->flags & (SWP_NOSIZE | SWP_SHOWWINDOW | SWP_HIDEWINDOW | SWP_FRAMECHANGED)) != 0;

                if (bypass_excluded) {
                    ctx->was_zoomed = zoomed;
                    ctx->was_iconic = iconic;
                    if (dpi != ctx->last_dpi) {
                        ctx->last_dpi = dpi;
                        ctx->caption_hwnd = nullptr;
                    }
                    if ((wpos->flags & SWP_NOSIZE) == 0) {
                        ctx->force_forward_pos_once = false;
                        if (ctx->flush_timer_armed) {
                            KillTimer(hwnd, kFlushTimerId);
                            ctx->flush_timer_armed = false;
                        }
                        ctx->pending_pos_flush = false;
                    }
                    return CallWindowProcW(ctx->appwin_wndproc, hwnd, msg, wParam, lParam);
                }

                if (HWND cap = resolve_caption_hwnd(ctx)) {
                    const LRESULT res = CallWindowProcW(ctx->prev_wndproc, hwnd, msg, wParam, lParam);
                    RECT crc{};
                    RECT cap_rc{};
                    if (GetClientRect(hwnd, &crc) && GetWindowRect(cap, &cap_rc)) {
                        const int cw = crc.right - crc.left;
                        const int cap_w = cap_rc.right - cap_rc.left;
                        if (cw > 0 && cap_w > 0) {
                            const int cap_x = (cw > cap_w) ? (cw - cap_w) : 0;
                            SetWindowPos(
                                cap,
                                nullptr,
                                cap_x,
                                0,
                                0,
                                0,
                                SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOOWNERZORDER);
                        }
                    }
                    ctx->pending_pos_flush = true;
                    SetTimer(hwnd, kFlushTimerId, kFlushDelayMs, nullptr);
                    ctx->flush_timer_armed = true;
                    return res;
                }
            }
            break;
        }
        default:
            break;
    }
    return CallWindowProcW(ctx->appwin_wndproc, hwnd, msg, wParam, lParam);
}

auto color_reference(uint8_t alpha, uint8_t red, uint8_t green, uint8_t blue) {
    return winrt::box_value(winrt::Windows::UI::Color{alpha, red, green, blue})
        .as<winrt::Windows::Foundation::IReference<winrt::Windows::UI::Color>>();
}

void apply_caption_palette(BridgeContext* ctx, bool dark) {
    const auto transparent = color_reference(0, 0, 0, 0);
    const auto foreground = dark
        ? color_reference(255, 243, 243, 243)
        : color_reference(255, 32, 32, 32);
    const auto hover_background = dark
        ? color_reference(0x18, 255, 255, 255)
        : color_reference(0x14, 0, 0, 0);
    const auto hover_foreground = dark
        ? color_reference(255, 255, 255, 255)
        : color_reference(255, 32, 32, 32);
    const auto pressed_background = dark
        ? color_reference(0x28, 255, 255, 255)
        : color_reference(0x1F, 0, 0, 0);
    const auto pressed_foreground = hover_foreground;
    const auto inactive_foreground = dark
        ? color_reference(255, 138, 138, 138)
        : color_reference(255, 118, 118, 118);
    const auto native_theme = dark
        ? winrt::Microsoft::UI::Windowing::TitleBarTheme::Dark
        : winrt::Microsoft::UI::Windowing::TitleBarTheme::Light;

    run_operation(ctx, L"AppWindowTitleBar::PreferredTheme", [&] {
        ctx->title_bar.PreferredTheme(native_theme);
    });
    run_operation(ctx, L"AppWindowTitleBar caption button palette", [&] {
        ctx->title_bar.ButtonBackgroundColor(transparent);
        ctx->title_bar.ButtonForegroundColor(foreground);
        ctx->title_bar.ButtonHoverBackgroundColor(hover_background);
        ctx->title_bar.ButtonHoverForegroundColor(hover_foreground);
        ctx->title_bar.ButtonPressedBackgroundColor(pressed_background);
        ctx->title_bar.ButtonPressedForegroundColor(pressed_foreground);
        ctx->title_bar.ButtonInactiveBackgroundColor(transparent);
        ctx->title_bar.ButtonInactiveForegroundColor(inactive_foreground);
    });
}

void prepare_runtime() {
    std::scoped_lock lock(g_init_mutex);
    if (!g_apartment_initialized) {
        const auto apartment_result = RoInitialize(RO_INIT_SINGLETHREADED);
        if (SUCCEEDED(apartment_result)) {
            g_apartment_initialized = true;
        } else if (apartment_result != RPC_E_CHANGED_MODE) {
            winrt::check_hresult(apartment_result);
        }
    }

    if (!g_bootstrap_initialized) {
        const PACKAGE_VERSION minimum_version{WINDOWSAPPSDK_RUNTIME_VERSION_UINT64};
        const auto bootstrap_result = MddBootstrapInitialize2(
            WINDOWSAPPSDK_RELEASE_MAJORMINOR,
            WINDOWSAPPSDK_RELEASE_VERSION_TAG_W,
            minimum_version,
            MddBootstrapInitializeOptions_None);
        winrt::check_hresult(bootstrap_result);
        g_bootstrap_initialized = true;
    }
}

int guard_call(BridgeContext* ctx, const auto& callback) {
    try {
        callback();
        return 0;
    } catch (const winrt::hresult_error& error) {
        if (ctx) {
            if (ctx->last_error.empty()) set_error(ctx, error.code(), error.message().c_str());
        } else {
            if (g_last_attach_error.empty()) set_attach_error(error.code(), error.message().c_str());
        }
    } catch (const std::exception& error) {
        std::wstring message(error.what(), error.what() + strlen(error.what()));
        if (ctx) {
            if (ctx->last_error.empty()) set_error(ctx, message);
        } else {
            if (g_last_attach_error.empty()) set_attach_error(message);
        }
    }
    return 1;
}

} // namespace

extern "C" int awtb_prepare() {
    return guard_call(nullptr, [] {
        g_last_attach_error.clear();
        prepare_runtime();
    });
}

extern "C" void* awtb_initialize(void* raw_hwnd) {
    g_last_attach_error.clear();
    BridgeContext* ctx = nullptr;
    if (guard_call(nullptr, [&]() {
        prepare_runtime();

        const auto hwnd = static_cast<HWND>(raw_hwnd);
        if (!IsWindow(hwnd)) {
            set_attach_error(L"The Qt window handle is not valid.");
            throw std::runtime_error("Invalid HWND");
        }

        bool customization_supported = false;
        run_operation(nullptr, L"AppWindowTitleBar::IsCustomizationSupported", [&] {
            customization_supported =
                winrt::Microsoft::UI::Windowing::AppWindowTitleBar::IsCustomizationSupported();
        });
        if (!customization_supported) {
            set_attach_error(L"AppWindowTitleBar customization is unavailable on this Windows installation.");
            throw std::runtime_error("AppWindowTitleBar unavailable");
        }

        ctx = new BridgeContext();

        winrt::Microsoft::UI::WindowId window_id{};
        const auto window_id_result = get_window_id(hwnd, &window_id);
        check_operation(ctx, window_id_result, L"Windowing_GetWindowIdFromWindow");

        const auto prev_wndproc = reinterpret_cast<WNDPROC>(GetWindowLongPtrW(hwnd, GWLP_WNDPROC));
        run_operation(ctx, L"AppWindow::GetFromWindowId", [&] {
            ctx->app_window = winrt::Microsoft::UI::Windowing::AppWindow::GetFromWindowId(window_id);
        });
        run_operation(ctx, L"AppWindow::TitleBar", [&] {
            ctx->title_bar = ctx->app_window.TitleBar();
        });
        run_operation(ctx, L"AppWindowTitleBar::ExtendsContentIntoTitleBar", [&] {
            ctx->title_bar.ExtendsContentIntoTitleBar(true);
        });
        apply_caption_palette(ctx, false);
        run_operation(ctx, L"AppWindowTitleBar::PreferredHeightOption", [&] {
            ctx->title_bar.PreferredHeightOption(
                winrt::Microsoft::UI::Windowing::TitleBarHeightOption::Tall);
        });
        const auto appwin_wndproc = reinterpret_cast<WNDPROC>(GetWindowLongPtrW(hwnd, GWLP_WNDPROC));
        refresh_metrics(ctx);
        ctx->hwnd = hwnd;
        const UINT initial_dpi = GetDpiForWindow(hwnd);
        ctx->last_dpi = initial_dpi > 0 ? initial_dpi : 96;
        ctx->was_zoomed = IsZoomed(hwnd) != FALSE;
        ctx->was_iconic = IsIconic(hwnd) != FALSE;
        // On re-attach to the same HWND after shutdown, AppWindow's subclass remains active
        // (prev_wndproc == appwin_wndproc), safely falling back without re-hooking.
        if (prev_wndproc && appwin_wndproc && prev_wndproc != appwin_wndproc) {
            ctx->prev_wndproc = prev_wndproc;
            ctx->appwin_wndproc = appwin_wndproc;
            if (SetPropW(hwnd, kBridgePropName, static_cast<HANDLE>(ctx))) {
                SetLastError(ERROR_SUCCESS);
                const auto replaced = SetWindowLongPtrW(
                    hwnd,
                    GWLP_WNDPROC,
                    reinterpret_cast<LONG_PTR>(&bridge_wndproc));
                if (replaced != 0 || GetLastError() == ERROR_SUCCESS) {
                    ctx->wndproc_hooked = true;
                } else {
                    RemovePropW(hwnd, kBridgePropName);
                }
            }
        }
        ctx->last_error.clear();
    }) != 0) {
        if (ctx) {
            unhook_wndproc(ctx);
            delete ctx;
        }
        return nullptr;
    }
    return ctx;
}

extern "C" const wchar_t* awtb_last_attach_error() {
    return g_last_attach_error.c_str();
}

extern "C" int awtb_set_theme(void* raw_ctx, int theme) {
    if (!raw_ctx) return 1;
    BridgeContext* ctx = static_cast<BridgeContext*>(raw_ctx);
    std::scoped_lock lock(ctx->mutex);
    return guard_call(ctx, [ctx, theme] {
        if (!refresh_metrics(ctx)) {
            throw std::runtime_error("AppWindowTitleBar unavailable");
        }
        apply_caption_palette(ctx, theme == 2);
        ctx->last_error.clear();
    });
}

extern "C" int awtb_set_drag_rectangles(void* raw_ctx, const AwtbRect* rects, size_t count) {
    if (!raw_ctx) return 1;
    BridgeContext* ctx = static_cast<BridgeContext*>(raw_ctx);
    maybe_flush_before_api(ctx, true);
    std::scoped_lock lock(ctx->mutex);
    return guard_call(ctx, [ctx, rects, count] {
        if (!refresh_metrics(ctx)) {
            throw std::runtime_error("AppWindowTitleBar unavailable");
        }

        std::vector<winrt::Windows::Graphics::RectInt32> regions;
        regions.reserve(count);
        for (size_t index = 0; index < count; ++index) {
            regions.push_back({rects[index].x, rects[index].y, rects[index].width, rects[index].height});
        }
        run_operation(ctx, L"AppWindowTitleBar::SetDragRectangles", [&] {
            ctx->title_bar.SetDragRectangles(
                winrt::array_view<winrt::Windows::Graphics::RectInt32 const>{regions});
        });
        ctx->last_error.clear();
    });
}

extern "C" int awtb_get_metrics(void* raw_ctx, AwtbMetrics* metrics) {
    if (!raw_ctx) return 1;
    BridgeContext* ctx = static_cast<BridgeContext*>(raw_ctx);
    maybe_flush_before_api(ctx);
    std::scoped_lock lock(ctx->mutex);
    return guard_call(ctx, [ctx, metrics] {
        if (!metrics || !refresh_metrics(ctx)) {
            set_error(ctx, L"Metrics output pointers are invalid.");
            throw std::runtime_error("Invalid metrics output");
        }
        metrics->left = ctx->title_bar.LeftInset();
        metrics->right = ctx->title_bar.RightInset();
        metrics->height = ctx->title_bar.Height();
    });
}

extern "C" int awtb_get_diagnostics(void* raw_ctx, AwtbDiagnostics* diagnostics) {
    if (!raw_ctx) return 1;
    BridgeContext* ctx = static_cast<BridgeContext*>(raw_ctx);
    maybe_flush_before_api(ctx);
    std::scoped_lock lock(ctx->mutex);
    return guard_call(ctx, [ctx, diagnostics] {
        if (!diagnostics || !ctx->hwnd || !refresh_metrics(ctx)) {
            set_error(ctx, L"Diagnostics output or attached HWND is invalid.");
            throw std::runtime_error("Invalid diagnostics state");
        }

        RECT window_rect{};
        RECT client_rect{};
        POINT client_origin{};
        check_win32_operation(ctx, GetWindowRect(ctx->hwnd, &window_rect), L"GetWindowRect");
        check_win32_operation(ctx, GetClientRect(ctx->hwnd, &client_rect), L"GetClientRect");
        check_win32_operation(ctx, ClientToScreen(ctx->hwnd, &client_origin), L"ClientToScreen");

        SetLastError(ERROR_SUCCESS);
        const auto style = GetWindowLongPtrW(ctx->hwnd, GWL_STYLE);
        if (style == 0 && GetLastError() != ERROR_SUCCESS) {
            check_win32_operation(ctx, FALSE, L"GetWindowLongPtrW(GWL_STYLE)");
        }
        SetLastError(ERROR_SUCCESS);
        const auto ex_style = GetWindowLongPtrW(ctx->hwnd, GWL_EXSTYLE);
        if (ex_style == 0 && GetLastError() != ERROR_SUCCESS) {
            check_win32_operation(ctx, FALSE, L"GetWindowLongPtrW(GWL_EXSTYLE)");
        }

        diagnostics->window_left = window_rect.left;
        diagnostics->window_top = window_rect.top;
        diagnostics->window_width = window_rect.right - window_rect.left;
        diagnostics->window_height = window_rect.bottom - window_rect.top;
        diagnostics->client_origin_x = client_origin.x;
        diagnostics->client_origin_y = client_origin.y;
        diagnostics->client_width = client_rect.right - client_rect.left;
        diagnostics->client_height = client_rect.bottom - client_rect.top;
        diagnostics->style = static_cast<uint64_t>(style);
        diagnostics->ex_style = static_cast<uint64_t>(ex_style);
        diagnostics->extends_content = ctx->title_bar.ExtendsContentIntoTitleBar() ? 1 : 0;
        diagnostics->left_inset = ctx->title_bar.LeftInset();
        diagnostics->right_inset = ctx->title_bar.RightInset();
        diagnostics->title_bar_height = ctx->title_bar.Height();
    });
}

extern "C" const wchar_t* awtb_last_error(void* raw_ctx) {
    if (!raw_ctx) return L"Invalid context pointer.";
    BridgeContext* ctx = static_cast<BridgeContext*>(raw_ctx);
    std::scoped_lock lock(ctx->mutex);
    return ctx->last_error.c_str();
}

extern "C" void awtb_shutdown(void* raw_ctx) {
    if (!raw_ctx) return;
    BridgeContext* ctx = static_cast<BridgeContext*>(raw_ctx);
    unhook_wndproc(ctx);
    {
        std::scoped_lock lock(ctx->mutex);
        ctx->title_bar = nullptr;
        ctx->app_window = nullptr;
        ctx->hwnd = nullptr;
        ctx->caption_hwnd = nullptr;
        ctx->prev_wndproc = nullptr;
        ctx->appwin_wndproc = nullptr;
        ctx->last_error.clear();
    }
    delete ctx;
}
