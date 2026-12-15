.pragma library

// Pure state machine behind ViewTransitionController.qml (tested from pytest via QJSEngine).
//
// idle ──request──▶ capturing ──captured──▶ fading ──fadeFinished──▶ idle
//                     ▲   │ request: queue         │
//                     └───┴──────── request ───────┘ (stop fade, capture again)
//
// capturing: the snapshot texture of the current screen is being rendered (one frame).
//            Requests made meanwhile join the queue and run together.
// fading:    the queued actions have run under the snapshot, which now fades out.
//
// reduce() returns the next state and the effects the controller performs, in order:
//   "capture"   freeze the current screen into the snapshot and wait one frame
//   "apply"     run effect.actions (the queued requests) in order
//   "fade"      start fading the snapshot out
//   "stopFade"  stop a running fade (the snapshot stays opaque)
//   "release"   drop the snapshot

function initial() {
    return { phase: "idle", queue: [] };
}

function reduce(state, event) {
    var phase = state.phase;
    if (event.type === "request") {
        if (phase === "idle")
            return { state: { phase: "capturing", queue: [event.action] }, effects: [{ type: "capture" }] };
        if (phase === "capturing")
            return { state: { phase: "capturing", queue: state.queue.concat([event.action]) }, effects: [] };
        if (phase === "fading")
            return { state: { phase: "capturing", queue: [event.action] },
                     effects: [{ type: "stopFade" }, { type: "capture" }] };
    } else if (event.type === "captured") {
        if (phase === "capturing")
            return { state: { phase: "fading", queue: [] },
                     effects: [{ type: "apply", actions: state.queue }, { type: "fade" }] };
    } else if (event.type === "fadeFinished") {
        if (phase === "fading")
            return { state: { phase: "idle", queue: [] }, effects: [{ type: "release" }] };
    }
    // Stale or out-of-order event (e.g. a fade stopped by a new request): nothing to do.
    return { state: state, effects: [] };
}
