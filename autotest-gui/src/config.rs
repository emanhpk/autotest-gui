//! Fixed settings of the app: what can be edited in "Advanced", and the apps the test cases use.

/// "Advanced" can be edited (app / APK overrides passed to the script). Locked for now: run with the defaults only.
pub const ADVANCED_EDITABLE: bool = false;
/// The test case file can be changed in "Advanced" (path box + "..." file dialog). Locked for now: the default
/// auto-test.yaml is used; "Default" stays usable to drop a file picked on an earlier start.
pub const TC_FILE_EDITABLE: bool = false;

/// An app the test cases use, overridable in "Advanced" (auto-test.sh flag; package or package/activity).
pub struct AppOverride {
    pub flag: &'static str,
    /// key of its name in strings/*.strings
    pub label: &'static str,
    /// what auto-test.sh uses when the field is empty
    pub default: &'static str,
    /// test family that needs it (None: both)
    pub family: Option<&'static str>,
    /// key of the test cases that use it in strings/*.strings
    pub used_by: &'static str,
}

pub const APPS: &[AppOverride] = &[
    AppOverride {
        flag: "--map-pkg",
        label: "app.map_pkg",
        default: "com.autoever.navi",
        family: None,
        used_by: "app.map_pkg.used_by",
    },
    AppOverride {
        flag: "--app1",
        label: "app.app1",
        default: "W: com.android.car.media, SL: radio / BT music",
        family: None,
        used_by: "app.app1.used_by",
    },
    AppOverride {
        flag: "--app1-close",
        label: "app.app1_close",
        default: "ai.umos.appmarket/.MainActivity",
        family: None,
        used_by: "app.app1_close.used_by",
    },
    AppOverride {
        flag: "--app2",
        label: "app.app2",
        default: "ai.umos.radioapp/ai.umos.mediaapp.main.screen.AutoPlayMediaAppActivity",
        family: None,
        used_by: "app.app2.used_by",
    },
    AppOverride {
        flag: "--landscape-app",
        label: "app.landscape_app",
        default: "com.mobis.app.manual / ai.umos.vehiclecontrol",
        family: None,
        used_by: "app.landscape_app.used_by",
    },
    AppOverride {
        flag: "--camera",
        label: "app.camera",
        default: "com.lge.app.car.camerahmi/.CameraAppActivity",
        family: None,
        used_by: "app.camera.used_by",
    },
    AppOverride { flag: "--phone", label: "app.phone", default: "com.mobis.app.phone", family: Some("SL"), used_by: "app.phone.used_by" },
    AppOverride {
        flag: "--vehicle-control",
        label: "app.vehicle_control",
        default: "ai.umos.vehiclecontrol",
        family: Some("SL"),
        used_by: "app.vehicle_control.used_by",
    },
    AppOverride {
        flag: "--bt-music",
        label: "app.bt_music",
        default: "com.hmg.app.car.btaudio/.MainActivity",
        family: Some("W"),
        used_by: "app.bt_music.used_by",
    },
    AppOverride {
        flag: "--call",
        label: "app.call",
        default: "com.hmg.app.car.btphonehmi/.MainActivity",
        family: Some("W"),
        used_by: "app.call.used_by",
    },
    AppOverride {
        flag: "--manual",
        label: "app.manual",
        default: "com.lge.app.car.manualhmi/.presentation.activities.MainActivity",
        family: Some("W"),
        used_by: "app.manual.used_by",
    },
    AppOverride {
        flag: "--gleo",
        label: "app.gleo",
        default: "ai.umos.ambientai/.GenesisLauncherAlias",
        family: Some("W"),
        used_by: "app.gleo.used_by",
    },
];
