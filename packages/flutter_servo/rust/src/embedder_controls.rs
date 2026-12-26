use std::collections::VecDeque;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, Instant};

use serde_json::{json, Value};
use servo::SelectElementOptionOrOptgroup as SelectItem;
use servo::{ContextMenu, ContextMenuItem, EmbedderControl, EmbedderControlId};

#[derive(Default)]
pub(crate) struct Controls {
    unload: Option<(u64, servo::AllowOrDenyRequest)>,
    navigation: Option<PendingNavigation>,
    events: VecDeque<Value>,
    menu: Option<(u64, ContextMenu)>,
    picker: Option<(u64, servo::FilePicker)>,
    select: Option<(u64, servo::SelectElement)>,
    tooltip: Option<EmbedderControlId>,
    dialog: Option<(u64, EmbedderControlId, servo::SimpleDialog)>,
    ime: Option<(EmbedderControlId, u64)>,
}

static NEXT_CONTROL_ID: AtomicU64 = AtomicU64::new(1);

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cancelled_updates_do_not_displace_live_decisions() {
        let mut controls = Controls::default();
        controls
            .events
            .push_back(json!({"type":"navigationRequest","id":1}));
        controls.cancel_event("select", "hideSelect", 2);
        for id in 3..1000 {
            controls.events.push_back(json!({"type":"select","id":id}));
            controls.cancel_event("select", "hideSelect", id);
            controls.queue_ime(json!({"type":"ime","id":id}));
        }
        assert_eq!(controls.events.len(), 3);
        assert_eq!(controls.events[0]["type"], "navigationRequest");
        assert_eq!(controls.events[1]["id"], 2);
        assert_eq!(controls.events[2]["id"], 999);
    }

    #[test]
    fn permission_notices_are_bounded() {
        let mut controls = Controls::default();
        for id in 0..1000 {
            controls.permission_denied(id.to_string());
        }
        assert_eq!(controls.events.len(), 64);
    }
}

struct PendingNavigation {
    id: u64,
    created: Instant,
    request: Option<servo::NavigationRequest>,
}

impl Drop for PendingNavigation {
    fn drop(&mut self) {
        if let Some(request) = self.request.take() {
            request.deny();
        }
    }
}

impl Controls {
    // A control cancelled before delivery needs neither a show nor a hide.
    // Preserve hides for earlier IDs already visible to the host.
    fn cancel_event(&mut self, kind: &str, hide: &str, id: u64) {
        let count = self.events.len();
        self.events.retain(|e| e["type"] != kind || e["id"] != id);
        if self.events.len() == count {
            self.events.push_back(json!({"type":hide,"id":id}));
        }
    }

    fn queue_ime(&mut self, update: Value) {
        self.events
            .retain(|e| e["type"] != "ime" && e["type"] != "hideIme");
        self.events.push_back(update);
    }

    pub fn request_unload(&mut self, request: servo::AllowOrDenyRequest) {
        if self.unload.is_some() {
            request.deny();
            return;
        }
        let id = NEXT_CONTROL_ID.fetch_add(1, Ordering::Relaxed);
        self.unload = Some((id, request));
        self.events
            .push_back(json!({"type":"beforeUnload","id":id}));
    }

    pub fn decide_unload(&mut self, id: u64, leave: bool) -> bool {
        if !self
            .unload
            .as_ref()
            .is_some_and(|(pending, _)| *pending == id)
        {
            return false;
        }
        let (_, request) = self.unload.take().unwrap();
        if leave {
            request.allow();
        } else {
            request.deny();
        }
        true
    }

    pub fn cancel_unload(&mut self) {
        if let Some((id, request)) = self.unload.take() {
            request.deny();
            self.cancel_event("beforeUnload", "hideBeforeUnload", id);
        }
    }

    pub fn redirect_blocked(&mut self) {
        if !self
            .events
            .iter()
            .any(|event| event["type"] == "redirectBlocked")
        {
            self.events.push_back(json!({"type":"redirectBlocked"}));
        }
    }
    pub fn permission_denied(&mut self, feature: String) {
        // Only advisory notifications may be dropped, never pending decisions.
        if self.events.len() >= 64 {
            return;
        }
        if !self
            .events
            .iter()
            .any(|event| event["type"] == "permissionDenied" && event["feature"] == feature)
        {
            self.events
                .push_back(json!({"type":"permissionDenied","feature":feature}));
        }
    }
    pub fn request_navigation(&mut self, request: servo::NavigationRequest) {
        self.expire_navigation();
        if self.navigation.is_some() {
            request.deny();
            return;
        }
        let id = NEXT_CONTROL_ID.fetch_add(1, Ordering::Relaxed);
        self.events
            .push_back(json!({"type":"navigationRequest","id":id,"url":request.url.as_str()}));
        self.navigation = Some(PendingNavigation {
            id,
            created: Instant::now(),
            request: Some(request),
        });
    }

    fn expire_navigation(&mut self) {
        if self
            .navigation
            .as_ref()
            .is_some_and(|p| p.created.elapsed() >= Duration::from_secs(5))
        {
            self.navigation.take();
            self.events
                .retain(|event| event["type"] != "navigationRequest");
        }
    }

    pub fn decide_navigation(&mut self, id: u64, allow: bool) -> bool {
        self.expire_navigation();
        if !self.navigation.as_ref().is_some_and(|p| p.id == id) {
            return false;
        }
        let mut pending = self.navigation.take().unwrap();
        if allow {
            pending.request.take().unwrap().allow();
        }
        true
    }
    pub fn popup_blocked(&mut self) {
        // A script may request many windows before Flutter drains events.
        if !self
            .events
            .iter()
            .any(|event| event["type"] == "popupBlocked")
        {
            self.events.push_back(json!({"type": "popupBlocked"}));
        }
    }

    pub fn title_changed(&mut self, title: Option<String>) {
        self.events.retain(|event| event["type"] != "title");
        self.events
            .push_back(json!({"type": "title", "title": title}));
    }

    pub fn show(&mut self, control: EmbedderControl) {
        let control_id = control.id();
        match control {
            EmbedderControl::SelectElement(select) => {
                self.cancel_transient();
                let id = NEXT_CONTROL_ID.fetch_add(1, Ordering::Relaxed);
                let rect = select.position();
                let mut items = Vec::new();
                for item in select.options() {
                    let options = match item {
                        SelectItem::Option(option) => std::slice::from_ref(option),
                        SelectItem::Optgroup { label, options } => {
                            if !label.is_empty() {
                                items.push(json!({"label":label}));
                            }
                            options.as_slice()
                        }
                    };
                    for option in options {
                        items.push(json!({"index":option.id,"label":option.label,
                            "disabled":option.is_disabled}));
                    }
                }
                self.events
                    .push_back(json!({"type":"select","id":id,"items":items,
                    "selected":select.selected_options(),"multiple":select.allow_select_multiple(),
                    "x":rect.min.x,"y":rect.min.y,"width":rect.width(),"height":rect.height()}));
                self.select = Some((id, select));
            }
            EmbedderControl::Tooltip(tip) => {
                self.tooltip = Some(tip.id);
                self.events.retain(|e| e["type"] != "tooltip");
                self.events.push_back(json!({"type":"tooltip","text":tip.text.chars().take(1024).collect::<String>()}));
            }
            EmbedderControl::SimpleDialog(dialog) => {
                if self.dialog.is_some() {
                    dialog.dismiss();
                    return;
                }
                let (kind, default) = match &dialog {
                    servo::SimpleDialog::Alert(_) => ("alert", ""),
                    servo::SimpleDialog::Confirm(_) => ("confirm", ""),
                    servo::SimpleDialog::Prompt(prompt) => ("prompt", prompt.current_value()),
                };
                let id = NEXT_CONTROL_ID.fetch_add(1, Ordering::Relaxed);
                self.events.push_back(json!({
                    "type": "scriptDialog", "id": id, "kind": kind,
                    "message": dialog.message().chars().take(4096).collect::<String>(),
                    "default": default.chars().take(4096).collect::<String>(),
                }));
                self.dialog = Some((id, control_id, dialog));
            }
            EmbedderControl::FilePicker(picker) => {
                if self.picker.is_some() {
                    picker.dismiss();
                    return;
                }
                let id = NEXT_CONTROL_ID.fetch_add(1, Ordering::Relaxed);
                let filters: Vec<_> = picker.filter_patterns().iter().map(|p| &p.0).collect();
                self.events.push_back(json!({"type":"filePicker", "id":id,
                    "multiple":picker.allow_select_multiple(), "filters":filters}));
                self.picker = Some((id, picker));
            }
            EmbedderControl::ContextMenu(menu) => {
                self.dismiss_menu();
                let id = NEXT_CONTROL_ID.fetch_add(1, Ordering::Relaxed);
                let rect = menu.position();
                let items: Vec<_> = menu
                    .items()
                    .iter()
                    .enumerate()
                    .map(|(index, item)| {
                        match item {
                            ContextMenuItem::Separator => json!({"separator": true}),
                            ContextMenuItem::Item {
                                label,
                                action,
                                enabled,
                            } => json!({
                                "index": index, "label": label,
                                // Multiple WebViews are not yet exposed by the browser API.
                                "enabled": *enabled && !matches!(action,
                                    servo::ContextMenuAction::OpenLinkInNewWebView |
                                    servo::ContextMenuAction::OpenImageInNewView),
                            }),
                        }
                    })
                    .collect();
                self.events
                    .push_back(json!({"type": "contextMenu", "id": id,
                    "x": rect.min.x, "y": rect.min.y, "items": items}));
                self.menu = Some((id, menu));
            }
            EmbedderControl::InputMethod(ime) => {
                let id = self
                    .ime
                    .filter(|(current, _)| *current == ime.id())
                    .map(|(_, id)| id)
                    .unwrap_or_else(|| NEXT_CONTROL_ID.fetch_add(1, Ordering::Relaxed));
                self.ime = Some((ime.id(), id));
                let rect = ime.position();
                self.queue_ime(json!({"type": "ime", "id": id, "text": ime.text(),
                    "cursor": ime.insertion_point(), "multiline": ime.multiline(),
                    "inputType": format!("{:?}", ime.input_method_type()),
                    "show": ime.allow_virtual_keyboard(),
                    "x": rect.min.x, "y": rect.min.y,
                    "width": rect.size().width, "height": rect.size().height}));
            }
            _ => {}
        }
    }

    pub fn hide(&mut self, id: EmbedderControlId) {
        if self.tooltip == Some(id) {
            self.hide_tooltip();
        }
        if self.select.as_ref().is_some_and(|(_, s)| s.id() == id) {
            self.cancel_transient();
        }
        if self
            .dialog
            .as_ref()
            .is_some_and(|(_, current, _)| *current == id)
        {
            self.cancel_dialog();
        }
        if self.picker.as_ref().is_some_and(|(_, p)| p.id() == id) {
            self.picker.take();
            self.events.retain(|e| e["type"] != "filePicker");
        }
        if self.ime.is_some_and(|(current, _)| current == id) {
            self.ime = None;
            self.queue_ime(json!({"type": "hideIme"}));
        }
        if self.menu.as_ref().is_some_and(|(_, menu)| menu.id() == id) {
            self.dismiss_menu();
        }
    }

    pub fn reset(&mut self) {
        self.navigation.take();
        self.picker.take();
        self.events.clear();
        self.cancel_unload();
        self.cancel_transient();
        self.cancel_dialog();
        self.dismiss_menu();
        if self.ime.take().is_some() {
            self.events.push_back(json!({"type": "hideIme"}));
        }
    }

    fn hide_tooltip(&mut self) {
        if self.tooltip.take().is_some() {
            self.events.retain(|e| e["type"] != "tooltip");
            self.events.push_back(json!({"type":"tooltip","text":null}));
        }
    }

    pub fn cancel_transient(&mut self) {
        self.hide_tooltip();
        if let Some((id, _)) = self.select.take() {
            self.cancel_event("select", "hideSelect", id);
        }
    }

    pub fn respond_select(&mut self, id: u64, selected: &Value) -> bool {
        let Some((pending, select)) = self.select.as_ref() else {
            return false;
        };
        if *pending != id {
            return false;
        }
        if selected.is_null() {
            // Dropping the request restores its original selection.
            self.select.take();
            return true;
        }
        let Ok(indices) = serde_json::from_value::<Vec<usize>>(selected.clone()) else {
            return false;
        };
        let multiple = select.allow_select_multiple();
        if !multiple && indices.len() != 1 {
            return false;
        }
        let mut remaining = indices
            .iter()
            .copied()
            .collect::<std::collections::HashSet<_>>();
        if remaining.len() != indices.len() {
            return false;
        }
        let original = select.selected_options();
        for item in select.options() {
            let options = match item {
                SelectItem::Option(option) => std::slice::from_ref(option),
                SelectItem::Optgroup { options, .. } => options.as_slice(),
            };
            for option in options {
                let chosen = remaining.remove(&option.id);
                if option.is_disabled
                    && (multiple || chosen)
                    && chosen != original.contains(&option.id)
                {
                    return false;
                }
            }
        }
        if !remaining.is_empty() {
            return false;
        }
        let (_, mut select) = self.select.take().unwrap();
        select.select(indices);
        select.submit();
        true
    }

    pub fn cancel_picker(&mut self) {
        self.picker.take();
        self.events.retain(|event| event["type"] != "filePicker");
    }

    pub fn cancel_dialog(&mut self) {
        if let Some((id, _, dialog)) = self.dialog.take() {
            dialog.dismiss();
            self.cancel_event("scriptDialog", "hideScriptDialog", id);
        }
    }

    pub fn respond_dialog(&mut self, id: u64, accept: bool, value: &Value) -> bool {
        if !self
            .dialog
            .as_ref()
            .is_some_and(|(current, _, _)| *current == id)
        {
            return false;
        }
        let (_, _, mut dialog) = self.dialog.take().unwrap();
        if !accept {
            dialog.dismiss();
        } else if let servo::SimpleDialog::Prompt(prompt) = &mut dialog {
            if let Some(value) = value.as_str().filter(|s| s.len() <= 16384) {
                prompt.set_current_value(value);
                dialog.confirm();
            } else {
                dialog.dismiss();
                return false;
            }
        } else {
            dialog.confirm();
        }
        true
    }

    fn dismiss_menu(&mut self) {
        if let Some((id, menu)) = self.menu.take() {
            menu.dismiss();
            self.cancel_event("contextMenu", "hideContextMenu", id);
        }
    }

    pub fn take_event(&mut self) -> Option<String> {
        self.expire_navigation();
        self.events.pop_front().map(|event| event.to_string())
    }

    pub fn ime_matches(&self, id: u64) -> bool {
        self.ime.is_some_and(|(_, current)| current == id)
    }

    pub fn respond_picker(&mut self, id: u64, paths: &Value) -> bool {
        if !self
            .picker
            .as_ref()
            .is_some_and(|(pending, _)| *pending == id)
        {
            return false;
        }
        let (_, mut picker) = self.picker.take().unwrap();
        let Some(values) = paths.as_array() else {
            return false;
        };
        if values.is_empty() {
            picker.dismiss();
            return true;
        }
        if values.len() > 64 || (!picker.allow_select_multiple() && values.len() != 1) {
            return false;
        }
        let mut selected = Vec::new();
        for value in values {
            let Some(path) = value.as_str().map(std::path::Path::new) else {
                return false;
            };
            #[cfg(windows)]
            if !matches!(path.components().next(), Some(std::path::Component::Prefix(prefix)) if matches!(prefix.kind(), std::path::Prefix::Disk(_)))
            {
                return false;
            }
            if !path.is_absolute() || !path.is_file() {
                return false;
            }
            selected.push(path.to_owned());
        }
        picker.select(&selected);
        picker.submit();
        true
    }

    pub fn respond(&mut self, id: u64, index: Option<usize>) -> bool {
        if !self
            .menu
            .as_ref()
            .is_some_and(|(pending, _)| *pending == id)
        {
            return false;
        }
        let (_, menu) = self.menu.take().unwrap();
        let action = index
            .and_then(|index| menu.items().get(index))
            .and_then(|item| match item {
                ContextMenuItem::Item {
                    action,
                    enabled: true,
                    ..
                } => Some(*action),
                _ => None,
            });
        if let Some(action) = action {
            menu.select(action);
        } else {
            menu.dismiss();
        }
        true
    }
}
