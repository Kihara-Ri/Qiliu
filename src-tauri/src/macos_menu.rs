//! The standard macOS menu. Without it the system shortcuts (quit, hide, minimize, close) do nothing.
use tauri::menu::{Menu, PredefinedMenuItem as Item, Submenu};
use tauri::{AppHandle, Runtime};

pub fn build<R: Runtime>(app: &AppHandle<R>) -> tauri::Result<Menu<R>> {
    let application = Submenu::with_items(app, "栖流", true, &[
        &Item::about(app, Some("关于栖流"), None)?,
        &Item::separator(app)?,
        &Item::hide(app, Some("隐藏栖流"))?,
        &Item::hide_others(app, Some("隐藏其他"))?,
        &Item::show_all(app, Some("全部显示"))?,
        &Item::separator(app)?,
        &Item::quit(app, Some("退出栖流"))?,
    ])?;
    let edit = Submenu::with_items(app, "编辑", true, &[
        &Item::undo(app, Some("撤销"))?,
        &Item::redo(app, Some("重做"))?,
        &Item::separator(app)?,
        &Item::cut(app, Some("剪切"))?,
        &Item::copy(app, Some("拷贝"))?,
        &Item::paste(app, Some("粘贴"))?,
        &Item::select_all(app, Some("全选"))?,
    ])?;
    let window = Submenu::with_items(app, "窗口", true, &[
        &Item::minimize(app, Some("最小化"))?,
        &Item::maximize(app, Some("缩放"))?,
        &Item::fullscreen(app, Some("进入全屏幕"))?,
        &Item::separator(app)?,
        &Item::close_window(app, Some("关闭窗口"))?,
    ])?;
    Menu::with_items(app, &[&application, &edit, &window])
}
