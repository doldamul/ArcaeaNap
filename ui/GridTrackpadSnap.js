.pragma library

var SNAP_DISTANCE = 120;
var TAIL_SPEED = 10;
var DECAY_WINDOW = 12;
var DECAY_SUM_SPAN = 6;
var MIN_MOMENTUM_SAMPLES = 18; // DECAY_WINDOW + DECAY_SUM_SPAN
// Per-event decay measured on macOS momentum (trackpad ~0.953, Logi mouse ~0.929).
// Clamping keeps integer-rounding plateaus from inflating the remaining distance.
var DECAY_MIN = 0.90;
var DECAY_MAX = 0.956;
var DEAD_ZONE = 1;
var LIFT_SETTLE_MS = 50;
var EVENT_MS = 8;
var SNAP_MIN_MS = 150;
var SNAP_MAX_MS = 600;
var PHASE_NONE = 0;
var PHASE_BEGIN = 1;
var PHASE_UPDATE = 2;
var PHASE_END = 3;
var PHASE_MOMENTUM = 4;

function _meanAbs3(arr, startIdx) {
    return (Math.abs(arr[startIdx]) + Math.abs(arr[startIdx + 1]) + Math.abs(arr[startIdx + 2])) / 3;
}

function _sumAbs(arr, startIdx, count) {
    var s = 0;
    for (var i = startIdx; i < startIdx + count; i++) {
        s += Math.abs(arr[i]);
    }
    return s;
}

// Remaining momentum distance from the tail of a macOS momentum stream.
// Decay is measured from two DECAY_SUM_SPAN-event sums `win` events apart (robust to the
// integer-rounded plateaus of small flicks) and clamped to the measured device range.
function tailRemaining(deltas, win) {
    if (!deltas || win <= 0 || deltas.length < win + DECAY_SUM_SPAN) {
        return NaN;
    }
    var len = deltas.length;
    var now = _meanAbs3(deltas, len - 3);
    var recent = _sumAbs(deltas, len - DECAY_SUM_SPAN, DECAY_SUM_SPAN);
    var earlier = _sumAbs(deltas, len - DECAY_SUM_SPAN - win, DECAY_SUM_SPAN);
    if (earlier === 0 || recent === 0) {
        return NaN;
    }
    var r = Math.pow(recent / earlier, 1 / win);
    r = Math.max(DECAY_MIN, Math.min(DECAY_MAX, r));
    var last = deltas[len - 1];
    var sign = last > 0 ? 1 : (last < 0 ? -1 : 0);
    return sign * now * r / (1 - r);
}

function pickSnapTarget(gestureStart, current, predicted, points, snapDistance, deadZone) {
    if (!points || points.length === 0) {
        return null;
    }
    var net = current - gestureStart;
    if (Math.abs(net) < deadZone) {
        return null;
    }
    var dir = net > 0 ? 1 : -1;
    var best = null;
    var bestDist = 0;
    for (var i = 0; i < points.length; i++) {
        var s = points[i];
        if ((s - gestureStart) * dir > 1e-6) {
            var dist = Math.abs(s - predicted);
            if (dist <= snapDistance) {
                if (best === null || dist < bestDist) {
                    best = s;
                    bestDist = dist;
                }
            }
        }
    }
    return best;
}

function snapDuration(distance, pxPerEvent) {
    var absDist = Math.abs(distance);
    var ms;
    if (pxPerEvent > 0) {
        ms = Math.round(3 * absDist * EVENT_MS / pxPerEvent);
    } else {
        ms = Math.round(150 + 0.5 * absDist);
    }
    if (ms < SNAP_MIN_MS) {
        return SNAP_MIN_MS;
    }
    if (ms > SNAP_MAX_MS) {
        return SNAP_MAX_MS;
    }
    return ms;
}

// snapDistance: optional per-pane override of SNAP_DISTANCE
function createTracker(snapDistance) {
    var snapDist = (typeof snapDistance === "number" && snapDistance > 0) ? snapDistance : SNAP_DISTANCE;
    var start = 0;
    var samples = [];
    var tailChecked = false;

    var tracker = {
        state: "idle"
    };

    function _handleMomentum(posDelta, currentPos, points) {
        if (posDelta === 0) {
            return { action: "none" };
        }
        samples.push(posDelta);
        var after = currentPos + posDelta;
        if (!tailChecked && samples.length >= MIN_MOMENTUM_SAMPLES) {
            var speed = _meanAbs3(samples, samples.length - 3);
            if (speed <= TAIL_SPEED) {
                tailChecked = true;
                var rem = tailRemaining(samples, DECAY_WINDOW);
                if (isNaN(rem)) {
                    return { action: "apply", delta: posDelta };
                }
                var target = pickSnapTarget(start, after, after + rem, points, snapDist, DEAD_ZONE);
                if (target !== null) {
                    tracker.state = "snapping";
                    return { action: "snap", target: target, velocity: speed };
                }
                tracker.state = "passthrough";
                return { action: "apply", delta: posDelta };
            }
        }
        return { action: "apply", delta: posDelta };
    }

    tracker.feed = function(phase, posDelta, currentPos, points) {
        var s = tracker.state;

        if (s === "idle") {
            if (phase === PHASE_UPDATE) {
                start = currentPos;
                tracker.state = "tracking";
                return { action: "apply", delta: posDelta };
            }
            if (phase === PHASE_MOMENTUM) {
                return { action: "apply", delta: posDelta };
            }
            return { action: "none" };
        }

        if (s === "tracking" || s === "released") {
            if (phase === PHASE_UPDATE) {
                if (s === "released") {
                    start = currentPos;
                    tracker.state = "tracking";
                }
                return { action: "apply", delta: posDelta };
            }
            if (phase === PHASE_END) {
                if (s === "tracking") {
                    tracker.state = "released";
                    return { action: "settle" };
                }
                return { action: "none" };
            }
            if (phase === PHASE_MOMENTUM) {
                samples = [];
                tailChecked = false;
                tracker.state = "momentum";
                return _handleMomentum(posDelta, currentPos, points);
            }
            return { action: "none" };
        }

        if (s === "momentum") {
            if (phase === PHASE_MOMENTUM) {
                return _handleMomentum(posDelta, currentPos, points);
            }
            if (phase === PHASE_UPDATE) {
                start = currentPos;
                tracker.state = "tracking";
                return { action: "apply", delta: posDelta };
            }
            if (phase === PHASE_END) {
                tracker.state = "idle";
                var endTarget = pickSnapTarget(start, currentPos, currentPos, points, snapDist, DEAD_ZONE);
                if (endTarget !== null) {
                    return { action: "snap", target: endTarget, velocity: 0 };
                }
                return { action: "none" };
            }
            return { action: "none" };
        }

        if (s === "passthrough") {
            if (phase === PHASE_MOMENTUM) {
                if (posDelta === 0) {
                    return { action: "none" };
                }
                return { action: "apply", delta: posDelta };
            }
            if (phase === PHASE_UPDATE) {
                start = currentPos;
                tracker.state = "tracking";
                return { action: "apply", delta: posDelta };
            }
            if (phase === PHASE_END) {
                tracker.state = "idle";
                return { action: "none" };
            }
            return { action: "none" };
        }

        if (s === "snapping") {
            if (phase === PHASE_MOMENTUM) {
                return { action: "swallow" };
            }
            if (phase === PHASE_END) {
                tracker.state = "idle";
                return { action: "none" };
            }
            if (phase === PHASE_BEGIN) {
                tracker.state = "idle";
                return { action: "stop" };
            }
            if (phase === PHASE_UPDATE) {
                start = currentPos;
                tracker.state = "tracking";
                return { action: "apply", delta: posDelta };
            }
            return { action: "none" };
        }

        if (s === "cancelled") {
            if (phase === PHASE_UPDATE || phase === PHASE_MOMENTUM) {
                return { action: "apply", delta: posDelta };
            }
            if (phase === PHASE_END) {
                tracker.state = "idle";
                return { action: "none" };
            }
            return { action: "none" };
        }

        return { action: "none" };
    };

    tracker.settleTimeout = function(currentPos, points) {
        if (tracker.state === "released") {
            tracker.state = "idle";
            var target = pickSnapTarget(start, currentPos, currentPos, points, snapDist, DEAD_ZONE);
            if (target !== null) {
                return { action: "snap", target: target, velocity: 0 };
            }
        }
        return { action: "none" };
    };

    tracker.cancel = function() {
        tracker.state = "cancelled";
    };

    tracker.reset = function() {
        tracker.state = "idle";
        start = 0;
        samples = [];
        tailChecked = false;
    };

    return tracker;
}
