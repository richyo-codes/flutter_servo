use std::cell::{Cell, RefCell};
use std::collections::VecDeque;

use servo::{JSValue, JavaScriptEvaluationError};

#[derive(Default)]
pub(super) struct Console {
    pub enabled: Cell<bool>,
    entries: RefCell<VecDeque<(String, String)>>,
}

impl Console {
    pub fn set_enabled(&self, enabled: bool) {
        self.enabled.set(enabled);
        if !enabled {
            self.entries.borrow_mut().clear();
        }
    }

    pub fn push(&self, level: &str, mut text: String) {
        if !self.enabled.get() {
            return;
        }
        if text.len() > 4096 {
            text.truncate(text.floor_char_boundary(4096));
            text.push_str("...");
            text.shrink_to_fit();
        }
        let mut entries = self.entries.borrow_mut();
        if entries.len() == 32 {
            entries.pop_front();
        }
        entries.push_back((level.into(), text));
    }

    pub fn take(&self, tab: u64) -> Option<String> {
        let (level, text) = self.entries.borrow_mut().pop_front()?;
        Some(serde_json::json!({"type":"console","tab":tab,"level":level,"text":text}).to_string())
    }

    pub fn result(&self, value: Result<JSValue, JavaScriptEvaluationError>) {
        match value {
            Ok(value) => {
                let mut output = String::new();
                display(&value, &mut output, 0);
                self.push("result", output);
            }
            Err(JavaScriptEvaluationError::EvaluationFailure(Some(error))) => self.push(
                "error",
                format!("{}\n{}", error.message, error.stack.unwrap_or_default()),
            ),
            Err(error) => self.push("error", format!("{error:?}")),
        }
    }
}

fn display(value: &JSValue, out: &mut String, depth: usize) {
    use std::fmt::Write;
    if depth > 8 {
        out.push_str("...");
        return;
    }
    match value {
        JSValue::Undefined => out.push_str("undefined"),
        JSValue::Null => out.push_str("null"),
        JSValue::Boolean(b) => out.push_str(if *b { "true" } else { "false" }),
        JSValue::Number(n) => out.push_str(&n.to_string()),
        JSValue::String(s) => {
            let _ = write!(out, "{s:?}");
        }
        JSValue::Array(items) => {
            out.push('[');
            for (i, item) in items.iter().enumerate() {
                if out.len() > 4096 {
                    break;
                }
                if i > 0 {
                    out.push_str(", ");
                }
                display(item, out, depth + 1);
            }
            out.push(']');
        }
        JSValue::Object(items) => {
            out.push('{');
            for (i, (key, item)) in items.iter().enumerate() {
                if out.len() > 4096 {
                    break;
                }
                if i > 0 {
                    out.push_str(", ");
                }
                let _ = write!(out, "{key:?}: ");
                display(item, out, depth + 1);
            }
            out.push('}');
        }
        other => {
            let _ = write!(out, "{other:?}");
        }
    }
}
