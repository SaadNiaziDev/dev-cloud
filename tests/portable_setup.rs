use devcloud_agent::portable_setup;
use serde_json::{json, to_value};

#[test]
fn maps_an_inventory_to_each_destination_and_filters_settings() {
    let input = json!({"report": {"schema_version": 1, "resources": [
        {"canonical_tool_id": "git", "version": "2.56.0"},
        {"canonical_tool_id": "gh"},
        {"canonical_tool_id": "vscode-extension:example.theme"},
        {"canonical_tool_id": "xcode"},
        {"canonical_tool_id": "--untrusted"}
    ]}, "local": {"editor_settings": [
        {"application": "VS Code", "key": "editor.tabSize", "value": "4"},
        {"application": "VS Code", "key": "terminal.integrated.env.windows", "value": "secret"}
    ]}});
    let bytes = serde_json::to_vec(&input).unwrap();
    let windows = to_value(portable_setup::plan(&bytes, "windows").unwrap()).unwrap();
    assert_eq!(windows["items"][1]["arguments"][6], "Git.Git");
    assert_eq!(windows["items"][0]["needs_sign_in"], true);
    assert_eq!(windows["items"][2]["action"], "extension_after_editor");
    assert_eq!(windows["items"][3]["action"], "manual");
    assert_eq!(
        windows["editor_settings"][0]["values_to_merge"],
        json!({"editor.tabSize": 4})
    );
    let mac = to_value(portable_setup::plan(&bytes, "macos").unwrap()).unwrap();
    assert_eq!(mac["items"][1]["arguments"][0], "brew");
    assert_eq!(
        mac["editor_settings"][0]["target_file"],
        "~/Library/Application Support/Code/User/settings.json"
    );
    assert!(portable_setup::plan(&bytes, "linux").is_err());
}
