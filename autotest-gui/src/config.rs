//! Fixed settings of the app: what can be edited in "Advanced", and the apps the test cases use.

/// "Advanced" can be edited (app / APK overrides passed to the script). Locked for now: run with the defaults only.
pub const ADVANCED_EDITABLE: bool = false;
/// The test case file can be changed in "Advanced" (path box + "..." file dialog). Locked for now: the default
/// auto-test.yaml is used; "Default" stays usable to drop a file picked on an earlier start.
pub const TC_FILE_EDITABLE: bool = false;

/// Text in both languages: (Vietnamese, English).
pub type Text2 = (&'static str, &'static str);

/// An app the test cases use, overridable in "Advanced" (auto-test.sh flag; package or package/activity).
pub struct AppOverride {
    pub flag: &'static str,
    pub label: Text2,
    /// what auto-test.sh uses when the field is empty
    pub default: &'static str,
    /// test family that needs it (None: both)
    pub family: Option<&'static str>,
    pub used_by: Text2,
}

/// The same text in both languages (TC ids, names).
const fn same(t: &'static str) -> Text2 {
    (t, t)
}

pub const APPS: &[AppOverride] = &[
    AppOverride {
        flag: "--map-pkg",
        label: same("Map / Navi"),
        default: "com.autoever.navi",
        family: None,
        used_by: ("hầu hết TC (app phía tài xế)", "most TCs (driver-side app)"),
    },
    AppOverride {
        flag: "--app1",
        label: same("App 1 (media)"),
        default: "W: com.android.car.media, SL: radio / BT music",
        family: None,
        used_by: ("TC bố cục, Window bar, full screen", "layout, Window bar, full screen TCs"),
    },
    AppOverride {
        flag: "--app1-close",
        label: ("App 1 (mở / đóng app)", "App 1 (open / close app)"),
        default: "ai.umos.appmarket/.MainActivity",
        family: None,
        used_by: same("W_1.0.28-31, 34-36, 41-44"),
    },
    AppOverride {
        flag: "--app2",
        label: same("App 2 (radio)"),
        default: "ai.umos.radioapp/ai.umos.mediaapp.main.screen.AutoPlayMediaAppActivity",
        family: None,
        used_by: same("W_1.0.28, 29, 32-36, 39-43, 46-48; SL_1.0.29, 30, 35, 38-43, 45, 50-52, 55-58"),
    },
    AppOverride {
        flag: "--landscape-app",
        label: ("App chỉ chạy ngang", "Landscape-only app"),
        default: "com.mobis.app.manual / ai.umos.vehiclecontrol",
        family: None,
        used_by: same("W_1.0.1, 12, 17, 18, 21, 24, 25, 32-36, 38, 46, 47; SL_1.0.15, 20, 27, 33-37, 46, 50, 51, 55-58"),
    },
    AppOverride {
        flag: "--camera",
        label: same("Camera"),
        default: "com.lge.app.car.camerahmi/.CameraAppActivity",
        family: None,
        used_by: same("W_1.0.41-43, SL_1.0.38-43"),
    },
    AppOverride { flag: "--phone", label: same("Phone"), default: "com.mobis.app.phone", family: Some("SL"), used_by: same("SL_1.0.59") },
    AppOverride {
        flag: "--vehicle-control",
        label: same("Vehicle control"),
        default: "ai.umos.vehiclecontrol",
        family: Some("SL"),
        used_by: same("SL_1.0.59"),
    },
    AppOverride {
        flag: "--bt-music",
        label: same("Bluetooth music"),
        default: "com.hmg.app.car.btaudio/.MainActivity",
        family: Some("W"),
        used_by: same("W_1.0.46"),
    },
    AppOverride {
        flag: "--call",
        label: same("Call"),
        default: "com.hmg.app.car.btphonehmi/.MainActivity",
        family: Some("W"),
        used_by: same("W_1.0.46, W_1.0.47"),
    },
    AppOverride {
        flag: "--manual",
        label: same("Manual"),
        default: "com.lge.app.car.manualhmi/.presentation.activities.MainActivity",
        family: Some("W"),
        used_by: same("W_1.0.46"),
    },
    AppOverride {
        flag: "--gleo",
        label: same("Gleo"),
        default: "ai.umos.ambientai/.GenesisLauncherAlias",
        family: Some("W"),
        used_by: same("W_1.0.47"),
    },
];
