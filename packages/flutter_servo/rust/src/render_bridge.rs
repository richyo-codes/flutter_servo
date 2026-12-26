use std::cell::{Cell, RefCell};
use std::ptr::null_mut;
use std::rc::Rc;
use std::slice;
use std::sync::{
    atomic::{AtomicBool, Ordering},
    Arc, OnceLock,
};
use std::time::Instant;

use dpi::PhysicalSize;
use euclid::Scale;
use gleam::gl;
use percent_encoding::{utf8_percent_encode, NON_ALPHANUMERIC};
use servo::{DeviceIntPoint, DeviceIntRect, DeviceIntSize};
use servo::{
    DevicePoint, EventLoopWaker, InputEvent, KeyState, LoadStatus, MouseButton, MouseButtonAction,
    MouseButtonEvent, MouseLeftViewportEvent, MouseMoveEvent, Preferences, RenderingContext,
    RgbaImage, Servo, ServoBuilder, SoftwareRenderingContext, WebView, WebViewBuilder,
    WebViewDelegate, WheelDelta, WheelEvent, WheelMode,
};
use url::Url;

use crate::accessibility::PageAccessibility;

fn log_elapsed_ms() -> u128 {
    static START: OnceLock<Instant> = OnceLock::new();
    START.get_or_init(Instant::now).elapsed().as_millis()
}

use crate::frame_size::FrameSize;

macro_rules! render_log {
    ($($arg:tt)*) => {
        eprintln!("[+{} ms] {}", log_elapsed_ms(), format_args!($($arg)*))
    };
}

mod console;
mod ffi;

#[derive(Clone)]
enum SessionContent {
    Url(Url),
    Html(String),
}

#[derive(Default)]
struct ProxyOverrides {
    http_proxy_uri: Option<String>,
    https_proxy_uri: Option<String>,
    no_proxy: Option<String>,
}

#[derive(Clone)]
struct SessionWaker {
    pending: Arc<AtomicBool>,
    callback: Arc<crate::wake_callback::WakeCallback>,
    #[cfg(target_os = "linux")]
    signal: Arc<crate::wake_signal::WakeSignal>,
}

impl EventLoopWaker for SessionWaker {
    fn clone_box(&self) -> Box<dyn EventLoopWaker> {
        Box::new(self.clone())
    }

    fn wake(&self) {
        self.pending.store(true, Ordering::Relaxed);
        self.callback.notify();
        #[cfg(target_os = "linux")]
        self.signal.notify();
    }
}

struct SessionDelegate {
    console: console::Console,
    confirm_unload: Cell<bool>,
    host_navigation_policy: Cell<bool>,
    allowed_origins: Option<Rc<Vec<url::Origin>>>,
    cursor_update: Cell<Option<servo::Cursor>>,
    favicon_dirty: Cell<bool>,
    status_dirty: Cell<bool>,
    navigation_start: Cell<Option<Instant>>,
    document_epoch: Cell<Option<u64>>,
    frame_ready: Cell<bool>,
    load_status: Cell<LoadStatus>,
    animating: Cell<bool>,
    frame_epoch: Cell<u64>,
    crashed: Cell<bool>,
    controls: RefCell<crate::embedder_controls::Controls>,
    accessibility: RefCell<PageAccessibility>,
}

impl Default for SessionDelegate {
    fn default() -> Self {
        Self {
            console: Default::default(),
            allowed_origins: None,
            confirm_unload: Cell::new(false),
            host_navigation_policy: Cell::new(false),
            cursor_update: Cell::new(Some(servo::Cursor::Default)),
            favicon_dirty: Cell::new(true),
            status_dirty: Cell::new(true),
            navigation_start: Cell::new(None),
            document_epoch: Cell::new(None),
            frame_ready: Cell::new(false),
            load_status: Cell::new(LoadStatus::Started),
            animating: Cell::new(false),
            frame_epoch: Cell::new(0),
            crashed: Cell::new(false),
            controls: RefCell::new(crate::embedder_controls::Controls::default()),
            accessibility: RefCell::default(),
        }
    }
}

impl SessionDelegate {
    fn begin_navigation(&self) {
        self.cursor_update.set(Some(servo::Cursor::Default));
        self.controls.borrow_mut().reset();
        self.navigation_start.set(Some(Instant::now()));
        self.document_epoch.set(None);
        self.frame_ready.set(false);
        self.load_status.set(LoadStatus::Started);
    }

    fn mark_frame_dirty(&self) {
        self.frame_ready.set(false);
    }

    fn record_first_paint(&self) {
        // Frames queued before the document signal can still show the old page.
        if self
            .document_epoch
            .get()
            .is_some_and(|epoch| epoch != self.frame_epoch.get())
        {
            if let Some(start) = self.navigation_start.take() {
                render_log!(
                    "flutter_servo: rust first document paint after {} ms",
                    start.elapsed().as_millis()
                );
            }
        }
    }
}

impl WebViewDelegate for SessionDelegate {
    fn show_console_message(&self, _: WebView, level: servo::ConsoleLogLevel, message: String) {
        if self.console.enabled.get() {
            self.console
                .push(&format!("{level:?}").to_ascii_lowercase(), message);
        }
    }

    fn request_unload(&self, _: WebView, request: servo::AllowOrDenyRequest) {
        if self.confirm_unload.get() && !self.crashed.get() {
            self.controls.borrow_mut().request_unload(request);
        } else {
            request.allow();
        }
    }

    fn notify_favicon_changed(&self, _: WebView) {
        self.favicon_dirty.set(true);
    }

    fn notify_status_text_changed(&self, _: WebView, _: Option<String>) {
        self.status_dirty.set(true);
    }

    fn load_web_resource(&self, _webview: WebView, load: servo::WebResourceLoad) {
        if load.request().is_for_main_frame
            && std::env::var("FLUTTER_SERVO_TRACE_STARTUP").as_deref() == Ok("1")
        {
            if load.request().is_redirect {
                render_log!("servo-startup document_redirect");
            } else {
                render_log!("servo-startup document_request");
            }
        }
        if load.request().is_redirect
            && (self.host_navigation_policy.get() || self.allowed_origins.is_some())
        {
            // In this Servo version the interceptor supplies request.url(),
            // the first URL in the chain, not the redirect destination.
            let main_frame = load.request().is_for_main_frame;
            let response = servo::WebResourceResponse::new(load.request().url.clone().into_url());
            load.intercept(response).cancel();
            if main_frame && !self.crashed.get() {
                self.controls.borrow_mut().redirect_blocked();
            }
        }
    }
    fn request_permission(&self, _webview: WebView, request: servo::PermissionRequest) {
        let feature = format!("{:?}", request.feature());
        request.deny();
        if !self.crashed.get() {
            self.controls.borrow_mut().permission_denied(feature);
        }
    }
    fn request_create_new(&self, _parent: WebView, request: servo::CreateNewWebViewRequest) {
        // Without a destination URL we cannot authorize or safely externalize it.
        drop(request);
        if !self.crashed.get() {
            self.controls.borrow_mut().popup_blocked();
        }
    }

    fn request_navigation(&self, _webview: WebView, request: servo::NavigationRequest) {
        if self
            .allowed_origins
            .as_ref()
            .is_none_or(|origins| permits_origin(origins, &request.url))
        {
            if self.crashed.get() {
                request.deny();
            } else if self.host_navigation_policy.get() {
                self.controls.borrow_mut().request_navigation(request);
            } else {
                request.allow();
            }
        } else {
            request.deny();
        }
    }
    fn notify_page_title_changed(&self, _webview: WebView, title: Option<String>) {
        if !self.crashed.get() {
            self.controls.borrow_mut().title_changed(title);
        }
    }

    fn notify_cursor_changed(&self, _webview: WebView, cursor: servo::Cursor) {
        if !self.crashed.get() {
            self.cursor_update.set(Some(cursor));
        }
    }

    fn notify_accessibility_tree_update(&self, _webview: WebView, update: accesskit::TreeUpdate) {
        self.accessibility.borrow_mut().update(update);
    }

    fn show_embedder_control(&self, _webview: WebView, control: servo::EmbedderControl) {
        if !self.crashed.get() {
            self.controls.borrow_mut().show(control);
        }
    }

    fn hide_embedder_control(&self, _webview: WebView, id: servo::EmbedderControlId) {
        self.controls.borrow_mut().hide(id);
    }

    fn notify_new_frame_ready(&self, _webview: WebView) {
        if self.crashed.get() {
            return;
        }
        self.frame_ready.set(true);
        self.frame_epoch.set(self.frame_epoch.get().wrapping_add(1));
    }

    fn notify_load_status_changed(&self, _webview: WebView, status: LoadStatus) {
        if self.crashed.get() {
            return;
        }
        render_log!("flutter_servo: rust delegate load status {status:?}");
        if matches!(status, LoadStatus::Started) {
            if self.navigation_start.get().is_none() || self.document_epoch.get().is_some() {
                self.navigation_start.set(Some(Instant::now()));
            }
            self.document_epoch.set(None);
            self.controls.borrow_mut().cancel_picker();
            self.controls.borrow_mut().cancel_transient();
            self.controls.borrow_mut().cancel_dialog();
        }
        if matches!(status, LoadStatus::HeadParsed | LoadStatus::Complete)
            && self.document_epoch.get().is_none()
        {
            self.document_epoch.set(Some(self.frame_epoch.get()));
        }
        self.load_status.set(status);
    }

    fn notify_animating_changed(&self, _webview: WebView, animating: bool) {
        self.animating.set(animating && !self.crashed.get());
    }

    fn notify_crashed(&self, _webview: WebView, reason: String, backtrace: Option<String>) {
        render_log!("flutter_servo: Servo page crashed: {reason}");
        if let Some(backtrace) = backtrace {
            eprintln!("{backtrace}");
        }
        self.crashed.set(true);
        self.cursor_update.set(Some(servo::Cursor::Default));
        self.accessibility.borrow_mut().set_root(None);
        self.controls.borrow_mut().reset();
        self.animating.set(false);
        self.frame_ready.set(false);
    }
}

struct ParkedTab {
    webview: Option<WebView>,
    delegate: Rc<SessionDelegate>,
    content: SessionContent,
    pending_navigation: bool,
}

struct ServoRenderSession {
    trace_first_paint: bool,
    active_tab: u64,
    parked: std::collections::HashMap<u64, ParkedTab>,
    ephemeral_storage: bool,
    cookie_clear_pending: Rc<Cell<bool>>,
    cookie_clear_done: Rc<Cell<Option<u64>>>,
    rendering_context: Option<Rc<dyn RenderingContext>>,
    // Concrete hardware context (Windows), kept alongside the trait object so
    // the DXGI share handle of the rendered frame can be exported to the host.
    gpu_context: Option<Rc<crate::gpu_context::GpuContext>>,
    servo: Option<Servo>,
    delegate: Rc<SessionDelegate>,
    webview: Option<WebView>,
    content: SessionContent,
    pending_navigation: bool,
    size: PhysicalSize<u32>,
    display_scale: f32,
    page_zoom: f32,
    accessibility_enabled: Cell<bool>,
    rendered_frame_epoch: u64,
    wake_pending: Arc<AtomicBool>,
    wake_callback: Arc<crate::wake_callback::WakeCallback>,
    focused: Cell<bool>,
    keyboard: RefCell<crate::keyboard_input::KeyboardState>,
    #[cfg(target_os = "linux")]
    wake_signal: Arc<crate::wake_signal::WakeSignal>,
}

impl ServoRenderSession {
    fn new(proxy_overrides: ProxyOverrides, user_agent: Option<String>) -> Result<Self, String> {
        let opts = storage_options(std::env::var_os("FLUTTER_SERVO_EPHEMERAL").as_deref())?;
        let ephemeral_storage = opts.temporary_storage && opts.config_dir.is_none();
        let allowed_origins = std::env::var_os("FLUTTER_SERVO_ALLOWED_ORIGINS")
            .map(|value| {
                let value = value
                    .into_string()
                    .map_err(|_| "Invalid navigation policy encoding")?;
                parse_origins(&value).map(Rc::new)
            })
            .transpose()?;
        render_log!("flutter_servo: rust session new start");
        let size = PhysicalSize::new(800, 600);
        render_log!("flutter_servo: rust session creating rendering context");
        let prefer_hardware = match std::env::var("FLUTTER_SERVO_GPU_TEXTURES").as_deref() {
            Ok("1") => true,
            Ok("0") => false,
            _ => cfg!(target_os = "windows"),
        };
        let mut gpu_context: Option<Rc<crate::gpu_context::GpuContext>> = None;
        let rendering_context: Rc<dyn RenderingContext> = if prefer_hardware {
            match crate::gpu_context::GpuContext::new(size) {
                Ok(context) => {
                    let rc: Rc<crate::gpu_context::GpuContext> = Rc::new(context);
                    gpu_context = Some(Rc::clone(&rc));
                    let ctx: Rc<dyn RenderingContext> = rc;
                    ctx
                }
                Err(error) => {
                    render_log!("flutter_servo: hardware context unavailable: {error:?}");
                    Rc::new(
                        SoftwareRenderingContext::new(size)
                            .map_err(|error| format!("rendering init failed: {error:?}"))?,
                    )
                }
            }
        } else {
            Rc::new(
                SoftwareRenderingContext::new(size)
                    .map_err(|error| format!("rendering init failed: {error:?}"))?,
            )
        };
        render_log!("flutter_servo: rust session making rendering context current");
        rendering_context
            .make_current()
            .map_err(|error| format!("software rendering activation failed: {error:?}"))?;
        let gl = rendering_context.gleam_gl_api();
        render_log!(
            "flutter_servo: Servo graphics vendor={:?} renderer={:?} version={:?}",
            gl.get_string(gl::VENDOR),
            gl.get_string(gl::RENDERER),
            gl.get_string(gl::VERSION),
        );

        let mut preferences = Preferences::default();
        if let Some(user_agent) = user_agent {
            preferences.user_agent = user_agent;
        }
        preferences.accessibility_enabled = true;
        if let Some(http_proxy_uri) = proxy_overrides.http_proxy_uri {
            preferences.network_http_proxy_uri = http_proxy_uri;
        }
        if let Some(https_proxy_uri) = proxy_overrides.https_proxy_uri {
            preferences.network_https_proxy_uri = https_proxy_uri;
        }
        if let Some(no_proxy) = proxy_overrides.no_proxy {
            preferences.network_http_no_proxy = no_proxy;
        }

        render_log!("flutter_servo: rust session building Servo");
        let wake_pending = Arc::new(AtomicBool::new(true));
        let wake_callback = Arc::new(crate::wake_callback::WakeCallback::default());
        #[cfg(target_os = "linux")]
        let wake_signal = Arc::new(
            crate::wake_signal::WakeSignal::new()
                .map_err(|error| format!("wake channel init failed: {error}"))?,
        );
        let servo = ServoBuilder::default()
            .opts(opts)
            .preferences(preferences)
            .event_loop_waker(Box::new(SessionWaker {
                pending: wake_pending.clone(),
                callback: wake_callback.clone(),
                #[cfg(target_os = "linux")]
                signal: wake_signal.clone(),
            }))
            .build();

        let delegate = Rc::new(SessionDelegate {
            allowed_origins,
            ..SessionDelegate::default()
        });

        Ok(Self {
            active_tab: 0,
            trace_first_paint: std::env::var("FLUTTER_SERVO_TRACE_STARTUP").as_deref() == Ok("1"),
            parked: Default::default(),
            cookie_clear_pending: Default::default(),
            ephemeral_storage,
            cookie_clear_done: Default::default(),
            rendering_context: Some(rendering_context),
            gpu_context,
            servo: Some(servo),
            delegate,
            // Build the first WebView with the requested content. Starting a demo
            // navigation here races the first host navigation before Servo spins.
            webview: None,
            content: SessionContent::Url(Url::parse("about:blank").unwrap()),
            pending_navigation: true,
            size,
            display_scale: 1.0,
            page_zoom: 1.0,
            accessibility_enabled: Cell::new(false),
            rendered_frame_epoch: 0,
            wake_pending,
            wake_callback,
            focused: Cell::new(false),
            keyboard: RefCell::new(crate::keyboard_input::KeyboardState::default()),
            #[cfg(target_os = "linux")]
            wake_signal,
        })
    }

    fn select_tab(&mut self, id: u64, close_previous: bool) -> bool {
        if id == self.active_tab {
            return !close_previous;
        }
        let next = self.parked.remove(&id).unwrap_or_else(|| ParkedTab {
            webview: None,
            delegate: Rc::new(SessionDelegate {
                allowed_origins: self.delegate.allowed_origins.clone(),
                host_navigation_policy: self.delegate.host_navigation_policy.clone(),
                ..Default::default()
            }),
            content: SessionContent::Url(Url::parse("about:blank").unwrap()),
            pending_navigation: true,
        });
        if let Some(view) = &self.webview {
            view.set_focused(false);
            view.set_accessibility_active(false);
            view.hide();
        }
        // Only the active tab can present UI. Never leave a script waiting
        // for a response from a parked WebView.
        next.delegate
            .console
            .enabled
            .set(self.delegate.console.enabled.get());
        next.delegate
            .confirm_unload
            .set(self.delegate.confirm_unload.replace(false));
        self.delegate.controls.borrow_mut().reset();
        let previous = ParkedTab {
            webview: std::mem::replace(&mut self.webview, next.webview),
            delegate: std::mem::replace(&mut self.delegate, next.delegate),
            content: std::mem::replace(&mut self.content, next.content),
            pending_navigation: std::mem::replace(
                &mut self.pending_navigation,
                next.pending_navigation,
            ),
        };
        if !close_previous {
            self.parked.insert(self.active_tab, previous);
        }
        self.active_tab = id;
        self.delegate.favicon_dirty.set(true);
        self.delegate.status_dirty.set(true);
        *self.keyboard.get_mut() = Default::default();
        if let Some(view) = &self.webview {
            view.show();
            view.set_focused(self.focused.get());
            view.resize(self.size);
            view.set_hidpi_scale_factor(Scale::new(self.display_scale));
            view.set_page_zoom(self.page_zoom);
            let root = view.set_accessibility_active(self.accessibility_enabled.get());
            self.delegate.accessibility.borrow_mut().set_root(root);
        }
        self.delegate.mark_frame_dirty();
        self.wake_pending.store(true, Ordering::Relaxed);
        true
    }

    fn set_url(&mut self, url: &str) -> bool {
        let Ok(url) = Url::parse(url) else {
            return false;
        };
        if self
            .delegate
            .allowed_origins
            .as_ref()
            .is_some_and(|origins| !permits_origin(origins, &url))
        {
            return false;
        }
        self.content = SessionContent::Url(url);
        self.pending_navigation = true;
        true
    }

    fn set_html(&mut self, html: &str) -> bool {
        if self.delegate.allowed_origins.is_some() {
            return false;
        }
        self.content = SessionContent::Html(html.to_owned());
        self.pending_navigation = true;
        true
    }

    fn go_back(&mut self) -> bool {
        let Some(webview) = self.webview.as_ref() else {
            return false;
        };
        if !webview.can_go_back() {
            return false;
        }
        self.delegate.begin_navigation();
        webview.go_back(1);
        true
    }

    fn go_forward(&mut self) -> bool {
        let Some(webview) = self.webview.as_ref() else {
            return false;
        };
        if !webview.can_go_forward() {
            return false;
        }
        self.delegate.begin_navigation();
        webview.go_forward(1);
        true
    }

    fn reload(&mut self) -> bool {
        if self.delegate.crashed.get() {
            self.pending_navigation = true;
            return true;
        }
        let Some(webview) = self.webview.as_ref() else {
            return false;
        };
        self.delegate.begin_navigation();
        webview.reload();
        true
    }

    fn navigation_state(&self) -> Option<(String, bool, bool)> {
        self.webview.as_ref().map(|webview| {
            (
                webview
                    .url()
                    .map_or_else(String::new, |url| url.to_string()),
                webview.can_go_back(),
                webview.can_go_forward(),
            )
        })
    }

    fn is_animating(&self) -> bool {
        self.delegate.animating.get()
    }

    fn load_progress(&self) -> u8 {
        if self.delegate.crashed.get() {
            3
        } else if matches!(
            self.delegate.load_status.get(),
            LoadStatus::Complete | LoadStatus::Stopped
        ) {
            2
        } else if self.delegate.frame_ready.get() {
            1
        } else {
            0
        }
    }

    fn poll(&self) -> bool {
        if self.delegate.crashed.get() {
            return false;
        }
        let has_pending_frame = self.delegate.frame_epoch.get() != self.rendered_frame_epoch;
        let was_woken = self.wake_pending.swap(false, Ordering::Relaxed);
        if !self.delegate.animating.get() && !has_pending_frame && !was_woken {
            return false;
        }
        // Event dispatch can invoke the paint delegate before render_rgba.
        if self
            .rendering_context
            .as_ref()
            .is_none_or(|context| context.make_current().is_err())
        {
            return false;
        }
        if let Some(servo) = self.servo.as_ref() {
            servo.spin_event_loop();
        }
        self.delegate.animating.get()
            || self.delegate.frame_epoch.get() != self.rendered_frame_epoch
    }

    fn send_mouse_move(&self, x: i32, y: i32) -> bool {
        self.webview
            .as_ref()
            .map(|webview| {
                webview.notify_input_event(InputEvent::MouseMove(MouseMoveEvent::new(
                    DevicePoint::new(x as f32, y as f32).into(),
                )));
                if let Some(servo) = self.servo.as_ref() {
                    servo.spin_event_loop();
                }
                true
            })
            .unwrap_or(false)
    }

    fn send_mouse_button(
        &self,
        x: i32,
        y: i32,
        button: MouseButton,
        action: MouseButtonAction,
    ) -> bool {
        let point = DevicePoint::new(x as f32, y as f32).into();
        self.webview
            .as_ref()
            .map(|webview| {
                webview.notify_input_event(InputEvent::MouseMove(MouseMoveEvent::new(point)));
                webview.notify_input_event(InputEvent::MouseButton(MouseButtonEvent::new(
                    action, button, point,
                )));
                true
            })
            .unwrap_or(false)
    }

    fn send_mouse_leave_viewport(&self) -> bool {
        self.webview
            .as_ref()
            .map(|webview| {
                webview.notify_input_event(InputEvent::MouseLeftViewport(
                    MouseLeftViewportEvent::default(),
                ));
                true
            })
            .unwrap_or(false)
    }

    fn send_mouse_wheel(&self, x: i32, y: i32, delta_x: i32, delta_y: i32) -> bool {
        self.webview
            .as_ref()
            .map(|webview| {
                webview.notify_input_event(InputEvent::Wheel(WheelEvent::new(
                    WheelDelta {
                        x: delta_x as f64,
                        y: delta_y as f64,
                        z: 0.0,
                        mode: WheelMode::DeltaPixel,
                    },
                    DevicePoint::new(x as f32, y as f32).into(),
                    self.keyboard.borrow().modifiers(),
                )));
                true
            })
            .unwrap_or(false)
    }

    fn send_keyboard_event(&self, key_label: &str, character: &str, key_state: KeyState) -> bool {
        let event = self
            .keyboard
            .borrow_mut()
            .event(key_label, character, key_state);
        self.webview
            .as_ref()
            .map(|webview| {
                use crate::keyboard_input::EditingShortcut;
                let input = match crate::keyboard_input::editing_shortcut(&event) {
                    Some(EditingShortcut::Copy) => {
                        InputEvent::EditingAction(servo::ClipboardAction::Copy)
                    }
                    Some(EditingShortcut::Cut) => {
                        InputEvent::EditingAction(servo::ClipboardAction::Cut)
                    }
                    Some(EditingShortcut::Paste) => {
                        InputEvent::EditingAction(servo::ClipboardAction::Paste)
                    }
                    None => InputEvent::Keyboard(servo::KeyboardEvent::new(event)),
                };
                webview.notify_input_event(input);
                true
            })
            .unwrap_or(false)
    }

    fn focus_webview(&self) {
        self.focused.set(true);
        if let Some(webview) = self.webview.as_ref() {
            webview.set_focused(true);
        }
    }

    fn blur_webview(&self) {
        self.focused.set(false);
        self.keyboard.borrow_mut().clear();
        if let Some(webview) = self.webview.as_ref() {
            webview.set_focused(false);
        }
    }

    fn paint(&mut self, size: &FrameSize) -> bool {
        if !self.prepare_for_render(size.width, size.height) {
            return false;
        }

        if let Some(servo) = self.servo.as_ref() {
            servo.spin_event_loop();
        } else {
            render_log!("flutter_servo: rust render missing Servo event loop");
            return false;
        }

        if let Some(webview) = self.webview.as_ref() {
            if self.trace_first_paint {
                render_log!("servo-startup paint_start");
            }
            webview.paint();
            self.delegate.record_first_paint();
        } else {
            render_log!("flutter_servo: rust render missing webview");
            return false;
        }

        if let Some(context) = self.rendering_context.as_ref() {
            context.prepare_for_rendering();
        }
        if self.trace_first_paint {
            render_log!("servo-startup paint_done");
            self.trace_first_paint = false;
        }
        self.rendered_frame_epoch = self.delegate.frame_epoch.get();
        true
    }

    fn render_image(&mut self, size: &FrameSize) -> Option<RgbaImage> {
        let (width, height) = (size.width, size.height);
        if !self.paint(size) {
            return None;
        }

        let source_rectangle = DeviceIntRect::from_origin_and_size(
            DeviceIntPoint::zero(),
            DeviceIntSize::new(width as i32, height as i32),
        );
        let Some(rendering_context) = self.rendering_context.as_ref() else {
            render_log!("flutter_servo: rust render missing rendering context");
            return None;
        };
        let Some(image) = rendering_context.read_to_image(source_rectangle) else {
            render_log!("flutter_servo: rust render framebuffer read failed");
            return None;
        };
        let gl = rendering_context.gleam_gl_api();
        loop {
            let error = gl.get_error();
            if error == 0 {
                break;
            }
            render_log!(
                "flutter_servo: rust render cleared GL error after framebuffer read: {error}"
            );
        }

        if image.width() != width || image.height() != height {
            return None;
        }
        self.rendered_frame_epoch = self.delegate.frame_epoch.get();
        Some(image)
    }

    /// Render into the offscreen pbuffer without reading it back over the CPU.
    /// The host imports the resulting frame through the cached DXGI share handle
    /// (see [`Self::shared_texture_info`]). Returns false when nothing painted.
    fn render_shared(&mut self, size: &FrameSize) -> bool {
        if !self.paint(size) {
            return false;
        }
        // The consumer runs on another D3D device. Without an exported fence,
        // finish producer writes before publishing; flush only submits them.
        if let Some(rendering_context) = self.rendering_context.as_ref() {
            rendering_context.gleam_gl_api().finish();
        }
        true
    }

    /// Whether this session renders through the hardware GPU context and can
    /// therefore export a shareable texture handle.
    fn shared_texture_supported(&self) -> bool {
        cfg!(windows) && self.gpu_context.is_some()
    }

    /// The cached DXGI share handle and size of the current rendered frame, or
    /// `None` when hardware texture sharing is unavailable.
    fn shared_texture_info(&self) -> Option<(usize, u32, u32)> {
        self.gpu_context.as_ref()?.cached_shared_texture()
    }

    fn render_rgba(&mut self, width: u32, height: u32, out_rgba: *mut u8, out_len: usize) -> bool {
        let Some(size) = FrameSize::new(width, height) else {
            return false;
        };
        let expected_len = size.rgba_len;
        if out_rgba.is_null() || out_len < expected_len {
            render_log!("flutter_servo: rust render rejected buffer");
            return false;
        }
        let Some(image) = self.render_image(&size) else {
            return false;
        };
        copy_image_into_buffer(&image, size.width, size.height, unsafe {
            slice::from_raw_parts_mut(out_rgba, expected_len)
        })
    }

    fn prepare_for_render(&mut self, width: u32, height: u32) -> bool {
        let Some(rendering_context) = self.rendering_context.as_ref() else {
            render_log!("flutter_servo: rust render missing rendering context");
            return false;
        };

        if rendering_context.make_current().is_err() {
            render_log!("flutter_servo: rust render failed to make context current");
            return false;
        }

        let requested_size = PhysicalSize::new(width, height);
        if self.size != requested_size {
            render_log!("flutter_servo: rust render resizing webview to {width}x{height}");
            if let Some(webview) = self.webview.as_ref() {
                webview.resize(requested_size);
            } else {
                rendering_context.resize(requested_size);
            }
            self.delegate.mark_frame_dirty();
            self.size = requested_size;
        }

        if self.pending_navigation {
            let Ok(url) = self.current_url() else {
                render_log!("flutter_servo: rust render failed to resolve content URL");
                return false;
            };
            render_log!("flutter_servo: rust render loading pending content");
            if self.webview.is_none() || self.delegate.crashed.get() {
                let Some(servo) = self.servo.as_ref() else {
                    render_log!("flutter_servo: rust render missing Servo for navigation");
                    return false;
                };
                // Keep the engine/context, but isolate callbacks from the failed WebView.
                let delegate = Rc::new(SessionDelegate {
                    confirm_unload: self.delegate.confirm_unload.clone(),
                    allowed_origins: self.delegate.allowed_origins.clone(),
                    host_navigation_policy: self.delegate.host_navigation_policy.clone(),
                    ..SessionDelegate::default()
                });
                delegate
                    .console
                    .enabled
                    .set(self.delegate.console.enabled.get());
                delegate.begin_navigation();
                let webview = WebViewBuilder::new(servo, rendering_context.clone())
                    .delegate(delegate.clone())
                    .hidpi_scale_factor(Scale::new(self.display_scale))
                    .url(url)
                    .build();
                webview.set_focused(self.focused.get());
                webview.resize(self.size);
                webview.set_page_zoom(self.page_zoom);
                let accessibility_root =
                    webview.set_accessibility_active(self.accessibility_enabled.get());
                delegate
                    .accessibility
                    .borrow_mut()
                    .set_root(accessibility_root);
                self.webview = Some(webview);
                self.delegate = delegate;
                self.rendered_frame_epoch = 0;
            } else if let Some(webview) = self.webview.as_ref() {
                self.delegate.begin_navigation();
                webview.load(url);
            } else {
                render_log!("flutter_servo: rust render missing webview for navigation");
                return false;
            }
            self.pending_navigation = false;
        }

        if let Some(servo) = self.servo.as_ref() {
            servo.spin_event_loop();
        }
        if self.delegate.crashed.get() {
            return false;
        }

        // A pending frame is normal. Let the wake-driven pump retry without blocking.
        if !self.delegate.frame_ready.get() && self.trace_first_paint {
            render_log!("servo-startup waiting_for_frame");
        }
        self.delegate.frame_ready.get()
    }

    fn current_url(&self) -> Result<Url, String> {
        match &self.content {
            SessionContent::Url(url) => Ok(url.clone()),
            SessionContent::Html(html) => data_url_for_html(html),
        }
    }
}

impl Drop for ServoRenderSession {
    fn drop(&mut self) {
        self.wake_callback.set(None, null_mut());
        render_log!("flutter_servo: rust session shutdown start");
        self.delegate.confirm_unload.set(false);
        self.delegate.controls.borrow_mut().reset();
        if let Some(context) = self.rendering_context.as_ref() {
            // Flutter may have changed the current GL context since the last paint.
            let _ = context.make_current();
        }
        self.parked.clear();
        let _ = self.webview.take();
        // Servo's destructor drains its shutdown protocol; an arbitrary delay adds
        // latency without proving its threads have stopped.
        let _ = self.servo.take();
        let _ = self.rendering_context.take();
        render_log!("flutter_servo: rust session shutdown complete");
    }
}

fn copy_image_into_buffer(image: &RgbaImage, width: u32, height: u32, out_rgba: &mut [u8]) -> bool {
    if image.width() != width || image.height() != height {
        return false;
    }

    let raw = image.as_raw();
    if raw.len() != out_rgba.len() {
        return false;
    }

    out_rgba.copy_from_slice(raw);
    true
}

fn storage_options(value: Option<&std::ffi::OsStr>) -> Result<servo::Opts, &'static str> {
    let mut opts = servo::Opts::default();
    match value.map(std::ffi::OsStr::to_str) {
        None | Some(Some("0")) => {}
        Some(Some("1")) => {
            opts.config_dir = None;
            opts.temporary_storage = true;
        }
        _ => return Err("FLUTTER_SERVO_EPHEMERAL must be 0 or 1"),
    }
    Ok(opts)
}

#[cfg(test)]
mod storage_policy_tests {
    use super::*;

    #[test]
    fn ephemeral_uses_temporary_storage_without_a_profile_directory() {
        let opts = storage_options(Some("1".as_ref())).unwrap();
        assert!(opts.config_dir.is_none());
        assert!(opts.temporary_storage);
        assert!(storage_options(Some("true".as_ref())).is_err());
        assert!(storage_options(Some("".as_ref())).is_err());
        assert_eq!(
            storage_options(None).unwrap().temporary_storage,
            servo::Opts::default().temporary_storage
        );
    }
}

fn permits_origin(origins: &[url::Origin], url: &Url) -> bool {
    url.scheme() == "https"
        && url.username().is_empty()
        && url.password().is_none()
        && origins.contains(&url.origin())
}

fn parse_origins(value: &str) -> Result<Vec<url::Origin>, &'static str> {
    if value.trim().is_empty() {
        return Ok(Vec::new());
    }
    value
        .split(',')
        .map(|entry| {
            let invalid = "Expected a comma-separated list of HTTPS origins";
            let entry = entry.trim();
            // URL parsing normalizes dot segments and missing or extra slashes.
            // Reject non-origin syntax before that information is lost.
            let (scheme, rest) = entry.split_once("://").ok_or(invalid)?;
            let authority = rest.strip_suffix('/').unwrap_or(rest);
            if !scheme.eq_ignore_ascii_case("https")
                || authority.is_empty()
                || authority.ends_with(':')
                || authority.contains(['/', '\\', '?', '#', '@'])
                || authority
                    .chars()
                    .any(|c| c.is_control() || c.is_whitespace())
            {
                return Err(invalid);
            }
            let url = Url::parse(entry).map_err(|_| invalid)?;
            if url.scheme() != "https"
                || url.host().is_none()
                || !url.username().is_empty()
                || url.password().is_some()
                || url.path() != "/"
                || url.query().is_some()
                || url.fragment().is_some()
            {
                return Err(invalid);
            }
            Ok(url.origin())
        })
        .collect()
}

#[cfg(test)]
mod origin_policy_tests {
    use super::*;

    #[test]
    fn rejects_malformed_entries_before_url_normalization() {
        assert!(parse_origins(" HTTPS://[::1]:8443/ , https://kiosk.example ").is_ok());
        for entry in [
            "https:kiosk.example",
            "https:///kiosk.example",
            "https://kiosk.example/path/..",
            "https://kiosk.example/%2e",
            "https://kiosk.example\\",
            "https://ki\tosk.example",
            "https://@kiosk.example",
            "https://kiosk.example:",
            "",
        ] {
            assert!(parse_origins(&format!("https://ok.example,{entry}")).is_err());
        }
    }

    #[test]
    fn matches_only_the_configured_https_origin() {
        let allowed = parse_origins("https://KIOSK.example:443").unwrap();
        assert!(permits_origin(
            &allowed,
            &Url::parse("https://kiosk.example/page").unwrap()
        ));
        for target in [
            "https://kiosk.example.invalid",
            "https://kiosk.example:444",
            "http://kiosk.example",
            "https://name@kiosk.example",
            "blob:https://kiosk.example/id",
            "file:///tmp/page",
        ] {
            assert!(
                !permits_origin(&allowed, &Url::parse(target).unwrap()),
                "{target}"
            );
        }
        assert!(parse_origins("https://kiosk.example/path").is_err());
        assert!(parse_origins("").unwrap().is_empty());
    }
}

fn data_url_for_html(html: &str) -> Result<Url, String> {
    Url::parse(&format!(
        "data:text/html;charset=utf-8,{}",
        utf8_percent_encode(html, NON_ALPHANUMERIC)
    ))
    .map_err(|error| format!("html data URL parse failed: {error}"))
}
