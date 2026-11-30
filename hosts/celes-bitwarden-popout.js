// KWin script: float Bitwarden's Firefox pop-out (passkey prompts, "pop out").
//
// Firefox opens it titled "Mozilla Firefox", like any other window, and only
// then retitles it. Konveyor reads its float rules when a window opens, so it
// has tiled the pop-out by then; this floats it when the title arrives. Same
// job as liquidark's dotfiles .config/hypr/rules/bitwarden.lua, and the same
// brief tiled flash first.
//
// Firefox titles a window the same way when a Bitwarden tab is selected, so
// only a newly opened window counts, and only once: tiling it by hand sticks.

const PREFIX = "Extension: (Bitwarden Password Manager)";
const NEW_FOR_MS = 10000;
const SETTLE_MS = 1000;
const WIDTH = 420;
const HEIGHT = 680;

function konveyor(method, args, done) {
    const call = ["org.kde.Konveyor", "/Konveyor", "org.kde.Konveyor", method].concat(args);
    if (done) {
        call.push(done);
    }
    callDBus.apply(null, call);
}

function action(id, name, args) {
    konveyor("Action", [JSON.stringify({ name: name, id: id, arguments: args || [] })]);
}

function bare(uuid) {
    return String(uuid).replace(/[{}]/g, "");
}

function floatWindow(window) {
    const uuid = bare(window.internalId);
    konveyor("Windows", [], reply => {
        const found = JSON.parse(reply).find(w => bare(w.uuid) === uuid);
        if (!found || found.is_floating) {
            return;
        }
        // Firefox takes the new size later (and not exactly: it has a minimum
        // width), so center on each size change until it settles.
        const started = Date.now();
        const recenter = (old) => {
            if (Date.now() - started > SETTLE_MS) {
                window.frameGeometryChanged.disconnect(recenter);
            } else if (old.width !== window.frameGeometry.width || old.height !== window.frameGeometry.height) {
                action(found.id, "center-window");
            }
        };
        window.frameGeometryChanged.connect(recenter);
        action(found.id, "move-window-to-floating");
        action(found.id, "set-window-width", [String(WIDTH)]);
        action(found.id, "set-window-height", [String(HEIGHT)]);
    });
}

workspace.windowAdded.connect(window => {
    if (window.resourceClass != "firefox") {
        return;
    }
    const opened = Date.now();
    const check = () => {
        const isNew = Date.now() - opened < NEW_FOR_MS;
        const isPopout = isNew && window.caption.startsWith(PREFIX);
        if (isPopout) {
            floatWindow(window);
        }
        if (isPopout || !isNew) {
            window.captionChanged.disconnect(check);
        }
    };
    window.captionChanged.connect(check);
    check();
});
