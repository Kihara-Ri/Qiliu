//! Native window geometry around the picture: the macOS resize constraint from the video's intrinsic
//! size, and the extra width for a column beside it (danmaku), so the picture keeps its size.
//! Keep the resize gesture in AppKit; resizing from JS would fight the mouse.
//! The commands are synchronous, so they run on the main thread and may use the NSWindow directly.
//! macOS frames are set on the NSWindow itself: Tauri applies `set_size` there asynchronously.
use std::sync::{Mutex, PoisonError};
use tauri::{State, WebviewWindow};

#[derive(Default)]
pub struct PlayerFrame(Mutex<Frame>);

#[derive(Default)]
struct Frame {
    column: Column,
    ratio: Option<(u32, u32)>,
}

/// What the window has been widened by. Points on macOS, physical pixels elsewhere.
#[derive(Default, Clone, Copy, PartialEq, Debug)]
struct Column {
    /// The column the page is showing, in CSS pixels; 0 when there is none.
    wanted: f64,
    added: f64,
    /// Left edge before and after, when the window had to move to stay on screen.
    moved: Option<(f64, f64)>,
}

#[tauri::command]
pub fn set_player_frame_ratio(
    window: WebviewWindow,
    state: State<'_, PlayerFrame>,
    width: u32,
    height: u32,
) -> Result<(), String> {
    if width == 0 || height == 0 {
        return Err("Invalid video dimensions".into());
    }
    let mut frame = state.0.lock().unwrap_or_else(PoisonError::into_inner);
    frame.ratio = Some((width, height));
    arrange(&window, &mut frame)?;
    Ok(())
}

/// Widens the window for a column of `width` CSS pixels, or gives that width back when it is 0.
/// Returns whether the window changed size. It does not when fullscreen or when the screen has no room;
/// the page then takes the column out of the picture.
#[tauri::command]
pub fn set_side_column(window: WebviewWindow, state: State<'_, PlayerFrame>, width: u32) -> Result<bool, String> {
    let mut frame = state.0.lock().unwrap_or_else(PoisonError::into_inner);
    frame.column.wanted = f64::from(width);
    arrange(&window, &mut frame)
}

#[cfg(target_os = "macos")]
fn arrange(window: &WebviewWindow, state: &mut Frame) -> Result<bool, String> {
    use objc2_app_kit::{NSWindow, NSWindowStyleMask};

    let raw = window.ns_window().map_err(|error| error.to_string())?;
    if raw.is_null() {
        return Ok(false);
    }
    // Tauri owns the NSWindow; this is its main thread.
    let native = unsafe { &*raw.cast::<NSWindow>() };
    // Native fullscreen may use the entire screen. CSS object-fit: contain
    // preserves the video itself while allowing the system fullscreen geometry.
    if native.styleMask().contains(NSWindowStyleMask::FullScreen) {
        return Ok(false);
    }
    let mut resized = false;
    if let Some(visible) = native.screen().map(|screen| screen.visibleFrame()) {
        let mut rect = native.frame();
        let (x, width, column) = widen(state.column, rect.origin.x, rect.size.width,
            state.column.wanted, visible.origin.x, visible.size.width);
        resized = width != rect.size.width;
        state.column = column;
        if resized || x != rect.origin.x {
            rect.origin.x = x;
            rect.size.width = width;
            native.setFrame_display(rect, true);
        }
    }
    if let Some((width, height)) = state.ratio {
        constrain(native, f64::from(width), f64::from(height), state.column.added);
    }
    Ok(resized)
}

#[cfg(all(desktop, not(target_os = "macos")))]
fn arrange(window: &WebviewWindow, state: &mut Frame) -> Result<bool, String> {
    use tauri::{PhysicalPosition, PhysicalSize};
    let failed = |error: tauri::Error| error.to_string();

    if window.is_fullscreen().map_err(failed)? || window.is_maximized().map_err(failed)? {
        return Ok(false);
    }
    let Some(monitor) = window.current_monitor().map_err(failed)? else {
        return Ok(false);
    };
    let area = monitor.work_area();
    let position = window.outer_position().map_err(failed)?;
    let outer = f64::from(window.outer_size().map_err(failed)?.width);
    let inner = window.inner_size().map_err(failed)?;
    let wanted = (state.column.wanted * window.scale_factor().map_err(failed)?).round();
    let (x, width, column) = widen(state.column, f64::from(position.x), outer, wanted,
        f64::from(area.position.x), f64::from(area.size.width));
    state.column = column;
    if width != outer {
        let next = (f64::from(inner.width) + width - outer).max(1.0) as u32;
        window.set_size(PhysicalSize::new(next, inner.height)).map_err(failed)?;
    }
    if x != f64::from(position.x) {
        window.set_position(PhysicalPosition::new(x as i32, position.y)).map_err(failed)?;
    }
    Ok(width != outer)
}

#[cfg(mobile)]
fn arrange(_window: &WebviewWindow, _state: &mut Frame) -> Result<bool, String> {
    Ok(false)
}

/// The new left edge and width: first gives back what was added, then adds `extra` if the screen holds it,
/// growing rightwards and moving left only as far as needed.
#[cfg(any(desktop, test))]
fn widen(column: Column, x: f64, width: f64, extra: f64, left: f64, available: f64) -> (f64, f64, Column) {
    if extra == column.added {
        return (x, width, column);
    }
    // Go back to where it was, unless it has been dragged elsewhere since.
    let mut x = match column.moved {
        Some((before, after)) if (after - x).abs() < 1.0 => before,
        _ => x,
    };
    let mut width = (width - column.added).max(1.0);
    let mut next = Column { wanted: column.wanted, added: 0.0, moved: None };
    if extra > 0.0 && width + extra <= available {
        width += extra;
        let placed = x.min(left + available - width).max(left);
        next.moved = (placed != x).then_some((x, placed));
        next.added = extra;
        x = placed;
    }
    (x, width, next)
}

#[cfg(target_os = "macos")]
fn constrain(window: &objc2_app_kit::NSWindow, width: f64, height: f64, column: f64) {
    use objc2_foundation::{NSPoint, NSRect, NSSize};

    let ratio = width / height;
    if !ratio.is_finite() || ratio <= 0.0 {
        return;
    }

    let frame = window.frame();
    let content = window.contentRectForFrameRect(frame);
    let visible = window.screen().map(|screen| screen.visibleFrame());
    let available_width = visible.map_or(content.size.width, |rect| {
        (rect.size.width - (frame.size.width - content.size.width)).max(1.0)
    });
    let available_height = visible.map_or(content.size.height, |rect| {
        (rect.size.height - (frame.size.height - content.size.height)).max(1.0)
    });

    // The ratio belongs to the picture alone; a column the window was widened for stays beside it.
    let available_width = (available_width - column).max(1.0);

    // The old minimum (640 × 360) makes portrait video unresizable on laptop
    // screens. Compact controls already adapt below 760 px; fit a smaller
    // portrait-friendly minimum while preserving the aspect ratio exactly.
    let (min_w, min_h) = minimum_size(ratio, available_width, available_height);
    window.setContentMinSize(NSSize::new(min_w + column, min_h));

    let (w, h) = fit_size(
        ratio,
        (content.size.width - column).max(1.0),
        content.size.height,
        min_w,
        available_width,
        available_height,
    );
    // AppKit can only lock one proportion, so with a column it is that of the whole content.
    window.setContentAspectRatio(if column > 0.0 {
        NSSize::new(w + column, h)
    } else {
        NSSize::new(width, height)
    });
    let w = w + column;
    if (w - content.size.width).abs() < 1.0 && (h - content.size.height).abs() < 1.0 {
        return;
    }
    // Keep the window's centre stable when the stream changes orientation.
    let mut next = window.frameRectForContentRect(NSRect::new(content.origin, NSSize::new(w, h)));
    next.origin = NSPoint::new(
        frame.origin.x + (frame.size.width - next.size.width) / 2.0,
        frame.origin.y + (frame.size.height - next.size.height) / 2.0,
    );
    if let Some(rect) = visible {
        next.origin.x = next.origin.x.clamp(rect.origin.x, (rect.origin.x + rect.size.width - next.size.width).max(rect.origin.x));
        next.origin.y = next.origin.y.clamp(rect.origin.y, (rect.origin.y + rect.size.height - next.size.height).max(rect.origin.y));
    }
    window.setFrame_display(next, true);
}

#[cfg(any(target_os = "macos", test))]
fn minimum_size(ratio: f64, available_w: f64, available_h: f64) -> (f64, f64) {
    let desired_w: f64 = if ratio < 1.0 { 320.0 } else { 640.0 };
    let desired_w = desired_w.max(360.0 * ratio);
    let w = desired_w.min(available_w).min(available_h * ratio);
    (w, w / ratio)
}

#[cfg(any(target_os = "macos", test))]
fn fit_size(ratio: f64, current_w: f64, current_h: f64, min_w: f64, available_w: f64, available_h: f64) -> (f64, f64) {
    let max_w = available_w.min(available_h * ratio);
    let w = current_w.min(current_h * ratio).clamp(min_w.min(max_w), max_w);
    (w, w / ratio)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn portrait_fits_laptop() {
        let r = 9.0 / 16.0;
        let (min_w, min_h) = minimum_size(r, 1440.0, 820.0);
        assert_eq!(min_w, 320.0);
        assert!(min_h < 820.0);
        let (w, h) = fit_size(r, 1280.0, 720.0, min_w, 1440.0, 820.0);
        assert_eq!((w, h), (405.0, 720.0));
        assert_eq!(w / h, r);
    }

    #[test]
    fn landscape_and_square_fit() {
        assert_eq!(fit_size(16.0 / 9.0, 1000.0, 720.0, 640.0, 1440.0, 820.0), (1000.0, 562.5));
        assert_eq!(fit_size(1.0, 405.0, 720.0, 640.0, 1440.0, 820.0), (640.0, 640.0));
    }

    #[test]
    fn column_widens_and_gives_back() {
        let (x, w, column) = widen(Column::default(), 100.0, 1000.0, 300.0, 0.0, 1600.0);
        assert_eq!((x, w, column.added), (100.0, 1300.0, 300.0));
        assert_eq!(widen(column, x, w, 0.0, 0.0, 1600.0), (100.0, 1000.0, Column::default()));
    }

    #[test]
    fn column_moves_left_only_as_needed_and_back() {
        let (x, w, column) = widen(Column::default(), 500.0, 1000.0, 300.0, 0.0, 1600.0);
        assert_eq!((x, w), (300.0, 1300.0));
        assert_eq!(widen(column, x, w, 0.0, 0.0, 1600.0).0, 500.0);
        // Dragged elsewhere while open: stays there.
        assert_eq!(widen(column, 40.0, w, 0.0, 0.0, 1600.0).0, 40.0);
    }

    #[test]
    fn column_that_does_not_fit_leaves_the_window() {
        let (x, w, column) = widen(Column::default(), 0.0, 1400.0, 300.0, 0.0, 1600.0);
        assert_eq!((x, w, column.added), (0.0, 1400.0, 0.0));
    }

    #[test]
    fn narrow_screen_caps_minimum() {
        let (w, h) = minimum_size(9.0 / 16.0, 300.0, 400.0);
        assert_eq!((w, h), (225.0, 400.0));
    }
}
