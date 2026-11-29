// celes's panel, applied to the one Plasma already made (see celes.nix,
// systemd.user.services.plasma-panel). Every step is safe to repeat and leaves
// anything it does not name alone. Throwing makes the service retry.
const powerPath = "/run/current-system/sw/share/applications/celes-power.desktop";
const trayShown = [
    "org.kde.plasma.volume",
    "org.kde.plasma.networkmanagement",
    "org.kde.plasma.battery",
    "org.kde.plasma.weather",
];

const panel = panels().find(p => p.widgets("org.kde.plasma.kickoff").length > 0);
if (!panel) {
    throw new Error("no panel with a Kickoff launcher");
}

panel.location = "top";
panel.height = 40;

const kickoff = panel.widgets("org.kde.plasma.kickoff")[0];
kickoff.currentConfigGroup = ["General"];
kickoff.writeConfig("icon", "nix-snowflake");

// Added to, never replaced, so items shown by hand stay shown.
panel.widgets("org.kde.plasma.systemtray").forEach(tray => {
    const list = key => String(tray.readConfig(key, "")).split(",").filter(s => s !== "");
    tray.currentConfigGroup = ["General"];
    tray.writeConfig("shownItems", [...new Set([...list("shownItems"), ...trayShown])]);
    tray.writeConfig("hiddenItems", list("hiddenItems").filter(s => !trayShown.includes(s)));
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
