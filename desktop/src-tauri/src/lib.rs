mod tools;

use tauri::image::Image;
use tauri::menu::{CheckMenuItem, Menu, MenuItem, PredefinedMenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{AppHandle, Emitter, Manager, Wry};
use tauri_plugin_window_state::StateFlags;

struct WindowMenu {
    pin: CheckMenuItem<Wry>,
    vertical: CheckMenuItem<Wry>,
}
struct AppMenu(Menu<Wry>);

#[tauri::command]
fn show_app_menu(window: tauri::Window, menu: tauri::State<'_, AppMenu>, x: f64, y: f64) -> tauri::Result<()> {
    window.popup_menu_at(&menu.0, tauri::LogicalPosition::new(x, y))
}

fn show_deck(app: &AppHandle) {
    if let Some(window) = app.get_webview_window("deck") {
        let _ = window.unminimize();
        let _ = window.show();
        let _ = window.set_focus();
    }
}

fn toggle_deck(app: &AppHandle) {
    if let Some(window) = app.get_webview_window("deck") {
        let visible = window.is_visible().unwrap_or(false) && !window.is_minimized().unwrap_or(false);
        if visible { let _ = window.hide(); } else { show_deck(app); }
    }
}

/// The Deck owns the window settings. The tray mirrors them.
#[tauri::command]
fn sync_window_menu(menu: tauri::State<'_, WindowMenu>, pinned: bool, vertical: bool) {
    let _ = menu.pin.set_checked(pinned);
    let _ = menu.vertical.set_checked(vertical);
}

pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| show_deck(app)))
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_window_state::Builder::new().with_state_flags(StateFlags::POSITION).build())
        .invoke_handler(tauri::generate_handler![
            show_app_menu,
            sync_window_menu,
            tools::platform_info,
            tools::find_tool,
            tools::run_tool,
            tools::prepare_profile,
            tools::install_codexbar,
            tools::state_path,
            tools::load_state,
            tools::save_state,
        ])
        .setup(|app| {
            // GTK otherwise uses the initial window size or the container's
            // 200px fallback as a minimum, leaving a transparent area around the Deck.
            #[cfg(target_os = "linux")]
            if let Some(deck) = app.get_webview_window("deck") {
                use gtk::prelude::{GtkWindowExt, WidgetExt};
                deck.gtk_window()?.set_default_size(1, 1);
                deck.default_vbox()?.set_size_request(1, 1);
            }
            let toggle = MenuItem::with_id(app, "toggle", "Show or Hide Deck", true, None::<&str>)?;
            let pin = CheckMenuItem::with_id(app, "pin", "Pin Above Other Windows", true, true, None::<&str>)?;
            let vertical = CheckMenuItem::with_id(app, "vertical", "Vertical Layout", true, false, None::<&str>)?;
            let refresh = MenuItem::with_id(app, "refresh", "Refresh Usage", true, None::<&str>)?;
            let restart = MenuItem::with_id(app, "restart", "Restart Token Burn", true, None::<&str>)?;
            let quit = MenuItem::with_id(app, "quit", "Quit Token Burn", true, None::<&str>)?;
            let menu = Menu::with_items(app, &[
                &toggle, &pin, &refresh, &vertical, &PredefinedMenuItem::separator(app)?, &restart, &quit,
            ])?;
            app.manage(AppMenu(Menu::with_items(app, &[&restart, &quit])?));
            app.manage(WindowMenu { pin, vertical });
            TrayIconBuilder::with_id("deck")
                .icon(Image::from_bytes(include_bytes!("../icons/tray.png"))?)
                .tooltip("Token Burn — Deck")
                .menu(&menu)
                .show_menu_on_left_click(false)
                // This global handler receives commands from both the tray and the Deck.
                .on_menu_event(|app, event| match event.id.as_ref() {
                    "toggle" => toggle_deck(app),
                    "pin" => { let _ = app.emit("tray-toggle-pin", ()); }
                    "vertical" => { let _ = app.emit("tray-toggle-vertical", ()); }
                    "refresh" => {
                        show_deck(app);
                        let _ = app.emit("tray-refresh", ());
                    }
                    "restart" => app.request_restart(),
                    "quit" => app.exit(0),
                    _ => {}
                })
                .on_tray_icon_event(|tray, event| {
                    if let TrayIconEvent::Click { button: MouseButton::Left, button_state: MouseButtonState::Up, .. } = event {
                        toggle_deck(tray.app_handle());
                    }
                })
                .build(app)?;
            Ok(())
        })
        .run(tauri::generate_context!())
        .expect("error while running Token Burn");
}
