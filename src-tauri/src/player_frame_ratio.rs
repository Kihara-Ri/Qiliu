//! macOS native resize constraint, based on the video's intrinsic display size.
//! Keep the resize gesture in AppKit; resizing from JS would fight the mouse.
use tauri::WebviewWindow;

#[tauri::command]
pub fn set_player_frame_ratio(window: WebviewWindow, width: u32, height: u32) -> Result<(), String> {
    if width == 0 || height == 0 {
        return Err("Invalid video dimensions".into());
    }

    #[cfg(target_os = "macos")]
    {
        let target = window.clone();
        window
            .run_on_main_thread(move || {
                if let Ok(raw) = target.ns_window() {
                    if !raw.is_null() {
                        // Tauri owns the NSWindow; use it only on its main thread.
                        let native = unsafe { &*raw.cast::<objc2_app_kit::NSWindow>() };
                        constrain(native, f64::from(width), f64::from(height));
                    }
                }
            })
            .map_err(|error| error.to_string())?;
    }
    #[cfg(not(target_os = "macos"))]
    let _ = window;

    Ok(())
}

#[cfg(target_os = "macos")]
fn constrain(window: &objc2_app_kit::NSWindow, width: f64, height: f64) {
    use objc2_app_kit::NSWindowStyleMask;
    use objc2_foundation::{NSPoint, NSRect, NSSize};

    // Native fullscreen may use the entire screen. CSS object-fit: contain
    // preserves the video itself while allowing the system fullscreen geometry.
    if window.styleMask().contains(NSWindowStyleMask::FullScreen) {
        return;
    }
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

    // The old minimum (640 × 360) makes portrait video unresizable on laptop
    // screens. Compact controls already adapt below 760 px; fit a smaller
    // portrait-friendly minimum while preserving the aspect ratio exactly.
    let (min_w, min_h) = minimum_size(ratio, available_width, available_height);
    window.setContentMinSize(NSSize::new(min_w, min_h));
    window.setContentAspectRatio(NSSize::new(width, height));

    let (w, h) = fit_size(
        ratio,
        content.size.width,
        content.size.height,
        min_w,
        available_width,
        available_height,
    );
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
    fn narrow_screen_caps_minimum() {
        let (w, h) = minimum_size(9.0 / 16.0, 300.0, 400.0);
        assert_eq!((w, h), (225.0, 400.0));
    }
}
