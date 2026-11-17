use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::BTreeMap;

#[derive(Deserialize)]
struct Inventory {
    schema_version: u32,
    resources: Vec<Tool>,
}

#[derive(Deserialize)]
struct Tool {
    canonical_tool_id: String,
    version: Option<String>,
}

#[derive(Deserialize)]
struct LocalExport {
    report: Inventory,
    local: Option<LocalPreferences>,
}

#[derive(Deserialize)]
struct LocalPreferences {
    #[serde(default)]
    editor_settings: Vec<Preference>,
}

#[derive(Deserialize)]
struct Preference {
    application: String,
    key: String,
    value: String,
}

#[derive(Serialize)]
pub struct PortablePlan {
    target: &'static str,
    destination_architecture: Option<&'static str>,
    destination_os_version: Option<String>,
    package_manager_detected: Option<bool>,
    prerequisites: &'static str,
    items: Vec<PlanItem>,
    editor_settings: Vec<EditorSettings>,
}

impl PortablePlan {
    pub fn install_windows_package(&self, tool: &str) -> Result<(), String> {
        if self.target != "windows" || !cfg!(target_os = "windows") {
            return Err("Run this command on the Windows destination".into());
        }
        let item = self
            .items
            .iter()
            .find(|item| item.tool == tool)
            .ok_or("Tool is not in the inventory")?;
        if item.action != "current_package"
            || item.arguments.first().map(String::as_str) != Some("winget")
        {
            return Err(
                "This item is already present or needs manual setup. Review its plan first.".into(),
            );
        }
        let winget = std::env::var_os("LOCALAPPDATA")
            .map(std::path::PathBuf::from)
            .filter(|path| path.is_absolute())
            .map(|path| path.join("Microsoft/WindowsApps/winget.exe"))
            .ok_or("Install Microsoft App Installer before running setup")?;
        let status = std::process::Command::new(winget)
            .args(&item.arguments[1..])
            .status()
            .map_err(|error| {
                format!("WinGet could not start. Check Microsoft App Installer. {error}")
            })?;
        if !status.success() {
            return Err(format!("WinGet did not complete the install ({status})"));
        }
        Ok(())
    }
}

#[derive(Serialize)]
struct EditorSettings {
    application: String,
    target_file: &'static str,
    values_to_merge: BTreeMap<String, Value>,
}

#[derive(Serialize)]
struct PlanItem {
    tool: String,
    backup_version: Option<String>,
    action: &'static str,
    arguments: Vec<String>,
    needs_sign_in: bool,
    installed_version: Option<String>,
}

fn safe(value: &str, limit: usize) -> bool {
    !value.is_empty()
        && value.len() <= limit
        && value.as_bytes()[0].is_ascii_alphanumeric()
        && value
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"._@:+-".contains(&b))
}

pub fn plan(bytes: &[u8], target: &str) -> Result<PortablePlan, String> {
    plan_for_destination(bytes, target, None)
}

pub fn plan_for_destination(
    bytes: &[u8],
    target: &str,
    destination: Option<&crate::model::Report>,
) -> Result<PortablePlan, String> {
    let (target, prerequisites) = match target {
        "macos" => (
            "macos",
            "Apple Command Line Tools and a working Homebrew installation.",
        ),
        "windows" => (
            "windows",
            "WinGet from Microsoft App Installer. Install VS Code before its extensions.",
        ),
        _ => return Err("target must be macos or windows".into()),
    };
    let (inventory, preferences) = match serde_json::from_slice::<LocalExport>(bytes) {
        Ok(export) => (
            export.report,
            export
                .local
                .map_or_else(Vec::new, |local| local.editor_settings),
        ),
        Err(_) => (
            serde_json::from_slice(bytes).map_err(|_| "Invalid inventory JSON")?,
            Vec::new(),
        ),
    };
    if inventory.schema_version != 1 || inventory.resources.len() > 5000 {
        return Err("Unsupported inventory schema or too many tools".into());
    }
    let destination = destination.filter(|report| report.host.platform == target);
    let mut rows = BTreeMap::new();
    for item in inventory.resources {
        let id = match item.canonical_tool_id.as_str() {
            "node" => "nodejs",
            "visual-studio-code" => "vscode",
            other => other,
        };
        if !safe(id, 120) {
            continue;
        }
        let package = match (target, id) {
            ("windows", "git") => Some("Git.Git"),
            ("windows", "gh") => Some("GitHub.cli"),
            ("windows", "nodejs") => Some("OpenJS.NodeJS.LTS"),
            ("windows", "vscode") => Some("Microsoft.VisualStudioCode"),
            ("macos", "git") => Some("git"),
            ("macos", "gh") => Some("gh"),
            ("macos", "nodejs") => Some("node"),
            ("macos", "vscode") => Some("visual-studio-code"),
            _ => None,
        };
        let (action, args): (&str, Vec<&str>) = if let Some(package) = package {
            match (target, id) {
                ("windows", _) => (
                    "current_package",
                    vec![
                        "winget", "install", "--source", "winget", "--exact", "--id", package,
                    ],
                ),
                (_, "vscode") => (
                    "current_package",
                    vec!["brew", "install", "--cask", package],
                ),
                _ => (
                    "current_package",
                    vec!["brew", "install", "--formula", package],
                ),
            }
        } else if let Some(extension) = id.strip_prefix("vscode-extension:").filter(|e| {
            e.split_once('.').is_some_and(|(publisher, name)| {
                [publisher, name].iter().all(|part| {
                    !part.is_empty() && part.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-')
                })
            })
        }) {
            (
                "extension_after_editor",
                vec!["code", "--install-extension", extension],
            )
        } else {
            ("manual", Vec::new())
        };
        let version = item.version.filter(|v| safe(v, 80));
        let row = rows.entry(id.to_owned()).or_insert_with(|| PlanItem {
            tool: id.to_owned(),
            backup_version: None,
            action,
            arguments: args.into_iter().map(str::to_owned).collect(),
            needs_sign_in: matches!(id, "gh" | "awscli" | "kubectl" | "docker"),
            installed_version: None,
        });
        if row.backup_version.is_none() {
            row.backup_version = version;
        }
    }
    if let Some(destination) = destination {
        for resource in &destination.resources {
            let Some(row) = rows.get_mut(&resource.canonical_tool_id) else {
                continue;
            };
            if row.action == "manual"
                || resource.installation_provider.as_deref() == Some("macos_system")
            {
                continue;
            }
            // A different or unknown version needs review. It must not trigger an upgrade.
            if row.action != "installed"
                || (row.backup_version.is_some() && resource.version == row.backup_version)
            {
                row.installed_version = resource.version.clone();
                row.action =
                    if row.backup_version.is_some() && resource.version == row.backup_version {
                        "installed"
                    } else {
                        "installed_review_version"
                    };
                row.arguments.clear();
            }
        }
    }
    let package_manager = if target == "macos" { "brew" } else { "winget" };
    Ok(PortablePlan {
        target,
        destination_architecture: destination.map(|report| report.host.architecture),
        destination_os_version: destination.and_then(|report| report.host.os_version.clone()),
        package_manager_detected: destination.map(|report| {
            report
                .resources
                .iter()
                .any(|item| item.canonical_tool_id == package_manager)
        }),
        prerequisites,
        items: rows.into_values().collect(),
        editor_settings: editor_settings(target, preferences),
    })
}

fn editor_settings(target: &str, preferences: Vec<Preference>) -> Vec<EditorSettings> {
    let mut settings = BTreeMap::new();
    for preference in preferences.into_iter().take(100) {
        let file = match (target, preference.application.as_str()) {
            ("macos", "VS Code") => "~/Library/Application Support/Code/User/settings.json",
            ("macos", "Cursor") => "~/Library/Application Support/Cursor/User/settings.json",
            ("windows", "VS Code") => "%APPDATA%/Code/User/settings.json",
            ("windows", "Cursor") => "%APPDATA%/Cursor/User/settings.json",
            _ => continue,
        };
        let value = match preference.key.as_str() {
            "editor.tabSize"
            | "editor.fontSize"
            | "editor.insertSpaces"
            | "editor.minimap.enabled" => {
                let Ok(value) = serde_json::from_str(&preference.value) else {
                    continue;
                };
                value
            }
            _ => Value::String(preference.value),
        };
        if crate::editor_metadata::allowed_value(&preference.key, &value).is_none() {
            continue;
        }
        let entry = settings.entry(file).or_insert_with(|| EditorSettings {
            application: preference.application,
            target_file: file,
            values_to_merge: BTreeMap::new(),
        });
        entry.values_to_merge.insert(preference.key, value);
    }
    settings.into_values().collect()
}
