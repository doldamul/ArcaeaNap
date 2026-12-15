import QtQuick

/**
 * SpinnerIndicator — 재사용 가능한 회전 스피너 컴포넌트.
 *
 * Properties:
 *   running (bool): 애니메이션 실행 여부 (유일한 제어 인터페이스)
 *   lineWidth (real): 호(arc)의 굵기 (default: 2)
 *   strokeColor (string): 호의 색상 (default: "white")
 *   radiusOffset (real): 반지름 = width/2 - radiusOffset (default: lineWidth)
 *
 * 사용 패턴:
 *   SpinnerIndicator {
 *       width: 64; height: 64
 *       running: someCondition
 *   }
 *
 * running이 false이면 자동으로 visible: false가 되어 표시와 애니메이션이 동시에 제어된다.
 *
 * 회전은 실제로 보일 때만 돈다(running && 아이템이 보임 && 창이 보임). 숨겨진 창이나
 * 숨겨진 부모 아래에서 무한 애니메이션이 돌면 QML 애니메이션 드라이버가 멈추지 않아
 * 메인 창이 조작 없이 매 프레임 다시 그려진다 (2026-12-07 성능 측정, 미리 만든 설정창).
 */
Canvas {
    id: spinnerCanvas

    property bool running: false
    property real lineWidth: 2
    property string strokeColor: "white"
    property real radiusOffset: lineWidth

    visible: running
    rotation: 0

    onPaint: {
        var ctx = getContext("2d")
        ctx.clearRect(0, 0, width, height)
        ctx.beginPath()
        ctx.arc(width / 2, height / 2, width / 2 - radiusOffset, 0, 1.4 * Math.PI)
        ctx.lineWidth = spinnerCanvas.lineWidth
        ctx.strokeStyle = spinnerCanvas.strokeColor
        ctx.lineCap = "round"
        ctx.stroke()
    }

    RotationAnimation on rotation {
        from: 0
        to: 360
        duration: 1000
        loops: Animation.Infinite
        // `visible` is the effective visibility (false under a hidden ancestor).
        running: spinnerCanvas.running && spinnerCanvas.visible
                 && spinnerCanvas.Window.window !== null && spinnerCanvas.Window.window.visible
    }

    onAvailableChanged: if (available) requestPaint()
}
