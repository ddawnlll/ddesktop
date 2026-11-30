// ddesktop/src/anim.goose — Lightweight ease-out motion curves for v0.0.4.
// Animations tick only while in flight; idle compositor returns to 0 wakeups.
namespace anim;

let WIN_OPEN_MS: u32  = 160;
let WS_SLIDE_MS: u32  = 180;
let LAUNCH_MS: u32    = 140;

// Cubic ease-out: 1 - (1 - t)^3, clamped to [0.0, 1.0].
fn ease_out(elapsed: u32, duration: u32) -> f32 {
    if duration == 0 || elapsed >= duration { return 1.0; }
    let t = (elapsed as f32) / duration;
    let inv = 1.0 - t;
    return 1.0 - inv * inv * inv;
}

// Linear interpolation between two f32 values.
fn lerp(a: f32, b: f32, t: f32) -> f32 {
    return a + (b - a) * t;
}

// Compute current [0..1] progress for an animation started at start_ms.
fn progress(now_ms: u32, start_ms: u32, dur_ms: u32, reduce_motion: bool) -> f32 {
    if reduce_motion || start_ms == 0 { return 1.0; }
    if now_ms <= start_ms { return 0.0; }
    return ease_out(now_ms - start_ms, dur_ms);
}

// True if an animation started at start_ms is still in flight.
fn is_active(now_ms: u32, start_ms: u32, dur_ms: u32, reduce_motion: bool) -> bool {
    if reduce_motion || start_ms == 0 { return false; }
    if now_ms < start_ms { return true; }
    return (now_ms - start_ms) < dur_ms;
}
