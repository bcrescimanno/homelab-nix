// liquidark's panel, applied to the one Plasma already made (see
// modules/desktop/plasma.nix). Every step is safe to repeat and leaves
// anything it does not name alone. Throwing makes the service retry.
const powerPath = "/run/current-system/sw/share/applications/liquidark-power.desktop";
const trayShown = [
    "org.kde.plasma.volume",
    "org.kde.plasma.networkmanagement",
    "org.kde.plasma.weather",
];

const panel = panels().find(p => p.widgets("org.kde.plasma.kickoff").length > 0);
if (!panel) {
    throw new Error("no panel with a Kickoff launcher");
}

panel.location = "top";
panel.height = 36;

const kickoff = panel.widgets("org.kde.plasma.kickoff")[0];
kickoff.currentConfigGroup = ["General"];
kickoff.writeConfig("icon", "nix-snowflake");

// Fixed spacers before the pager and the window list: 12 plus the panel's own
// 4 either side is liquidark's 20. Placed by coordinates, because `index` reads
// the saved order, which lags a widget just added. Right to left, so the first
// spacer does not move the second one's target. `geometry` counts from the
// window's edge and addWidget from the layout's, which starts at Kickoff.
["org.kde.plasma.icontasks", "org.kde.plasma.pager"].forEach(type => {
    const target = panel.widgets(type)[0];
    if (!target || panel.widgets("org.kde.plasma.panelspacer").some(s => s.index === target.index - 1)) {
        return;
    }
    if (!(target.geometry.width > 0)) {
        throw new Error(type + " is not laid out yet");
    }
    const x = target.geometry.x - kickoff.geometry.x + 1;
    const spacer = panel.addWidget("org.kde.plasma.panelspacer", x, 0);
    spacer.currentConfigGroup = ["General"];
    spacer.writeConfig("length", 12);
    spacer.writeConfig("expanding", false);
});

// Added to, never replaced, so items shown by hand stay shown.
panel.widgets("org.kde.plasma.systemtray").forEach(tray => {
    const list = key => String(tray.readConfig(key, "")).split(",").filter(s => s !== "");
    tray.currentConfigGroup = ["General"];
    tray.writeConfig("shownItems", [...new Set([...list("shownItems"), ...trayShown])]);
    tray.writeConfig("hiddenItems", list("hiddenItems").filter(s => !trayShown.includes(s)));
    // Merkuro's Contacts. It stays in knownItems, so Plasma does not add it back.
    tray.writeConfig("extraItems", list("extraItems").filter(s => s !== "org.kde.merkuro.contact.applet"));
});

panel.widgets("org.kde.plasma.showdesktop").forEach(w => w.remove());

// Lock/Logout's icons are hardcoded and not red, so the stock Icon widget.
// localPath, not url: a url is copied to ~/.local/share/plasma_icons (twice,
// when set from here) and the copy would never follow the original.
const isPower = w => {
    w.currentConfigGroup = [];
    return String(w.readConfig("localPath", "")) === powerPath;
};
if (!panel.widgets("org.kde.plasma.icon").some(isPower)) {
    const power = panel.addWidget("org.kde.plasma.icon");
    power.currentConfigGroup = [];
    power.writeConfig("localPath", powerPath);
}

// No icons on the desktop, as on Hyprland, without deleting ~/Desktop: Wine,
// Lutris and Steam keep writing launchers there. This is the desktop's own
// filter (Configure Desktop and Wallpaper → Filter: Files "Hide matching",
// pattern *). The files stay in ~/Desktop, and the file manager still shows them.
desktops().forEach(desktop => {
    desktop.currentConfigGroup = ["General"];
    desktop.writeConfig("filterMode", 2); // 0 show all, 1 show matching, 2 hide matching
    desktop.writeConfig("filterPattern", "*");
});
