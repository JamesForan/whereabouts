// Test harness: a stand-in for the Omarchy shell that loads Overlay.qml the
// way the shell does and feeds it one fixture's window-list output (see
// tests/qml/run). The overlay is never opened, so nothing appears on screen.
//
// Checks that the list builds and that typing filters it. Results are printed
// as RESULT lines; any QML warning from the plugin fails the run.
import QtQuick
import Quickshell

ShellRoot {
  id: harness

  property var overlay: null
  property string launched: ""
  property var ran: null

  function fail(message) {
    console.error("RESULT FAIL " + message)
    Qt.quit()
  }

  Component.onCompleted: {
    const component = Qt.createComponent(Quickshell.env("PLUGIN_ENTRY"), Component.PreferSynchronous)
    if (component.status !== Component.Ready) {
      harness.fail("load: " + component.errorString())
      return
    }
    // Stand-in for the app library the shell hands "menu" plugins: one app,
    // "Stubapp", matched by any text it starts with, plus a "Twin" app that
    // has two launchers (a web app installed twice).
    const stubEntry = { id: "stubapp.desktop", icon: "" }
    const twinEntries = [{ id: "twin.desktop", icon: "" }, { id: "chrome-twin-Default.desktop", icon: "" }]
    const appLibrary = {
      sortedEntries: function(query) {
        const q = String(query).trim().toLowerCase()
        if (q && "twin".indexOf(q) === 0) return twinEntries.map(function(e) { return { entry: e } })
        return q && "stubapp".indexOf(q) === 0 ? [{ entry: stubEntry }] : []
      },
      entryName: function(entry) { return entry.id === "stubapp.desktop" ? "Stubapp" : "Twin" },
      entrySubtext: function(entry) { return "Test app" },
      iconSource: function(icon) { return "" },
      refreshIcons: function() {},
      launch: function(id, name) { harness.launched = id }
    }
    harness.overlay = component.createObject(null, { shell: { appLibrary: appLibrary, hide: function() {} } })
    if (!harness.overlay) {
      harness.fail("createObject returned null")
      return
    }

    const raw = Quickshell.env("WINDOW_LIST_JSON")
    const groups = JSON.parse(raw).groups || []
    const windows = [].concat.apply([], groups.map(function(g) { return g.windows || [] }))
    harness.overlay.load(raw)
    if (harness.overlay.opened) {
      harness.fail("overlay opened itself")
      return
    }
    if (harness.overlay.groups.length !== groups.length) {
      harness.fail("loaded " + harness.overlay.groups.length + " groups, fixture has " + groups.length)
      return
    }
    if (windows.length > 0 && harness.overlay.selectedIndex < 0) {
      harness.fail("no window selected after loading " + windows.length + " windows")
      return
    }
    const named = windows.filter(function(w) { return w.app })[0]
    if (named) {
      harness.overlay.setQuery(String(named.app).split(/\s+/)[0])
      if (harness.overlay.selectedIndex < 0) {
        harness.fail("typing \"" + named.app + "\" matched nothing")
        return
      }
    }
    harness.overlay.setQuery("zz-no-such-window-zz")
    if (harness.overlay.selectedIndex !== -1) {
      harness.fail("a query matching nothing still selected a row")
      return
    }
    // An app that no window matches is offered under "Open" and is what Enter takes.
    harness.overlay.setQuery("stuba")
    const sel = harness.overlay.selectedIndex
    if (sel < 0) {
      harness.fail("typing an app name offered nothing")
      return
    }
    harness.overlay.activate(sel)
    if (harness.launched !== "stubapp.desktop") {
      harness.fail("Enter on the app row launched \"" + harness.launched + "\"")
      return
    }
    // Two launchers with one name are offered once.
    harness.overlay.setQuery("twin")
    var twins = 0
    for (var i = 0; i < harness.overlay.rowCount(); i++) {
      if (harness.overlay.rowAt(i).kind === "app") twins++
    }
    if (twins !== 1) {
      harness.fail("an app with two launchers was offered " + twins + " times")
      return
    }
    // Keybindings are searchable by description, and a workspace digit that
    // turns out to start a word ("1password") searches the whole text.
    const binds = JSON.parse(raw).binds || []
    const quick = binds.filter(function(b) { return /^1Password/.test(b.desc) })[0]
    if (quick) {
      harness.overlay.setQuery("quick access")
      var row = harness.overlay.rowAt(harness.overlay.selectedIndex)
      if (!row || row.kind !== "bind" || row.appId !== quick.id) {
        harness.fail("typing \"quick access\" didn't select the " + quick.desc + " bind")
        return
      }
      harness.overlay.setQuery("")
      harness.overlay.setFilter("1")
      harness.overlay.setQuery("password")
      row = harness.overlay.rowAt(harness.overlay.selectedIndex)
      if (harness.overlay.searchText !== "1password" || !row || row.appId !== quick.id) {
        harness.fail("\"1\" then \"password\" searched \"" + harness.overlay.searchText + "\"")
        return
      }
      harness.overlay.setFilter("")
    }
    // Shift+Enter on a window asks where to send it; a target's key moves it
    // there, and the window's own workspace does nothing.
    harness.overlay.scriptRunner = function(args) { harness.ran = args }
    const targets = JSON.parse(raw).targets || []
    harness.overlay.setQuery("")
    harness.overlay.setFilter("")
    const pickRow = harness.overlay.rowAt(harness.overlay.selectedIndex)
    if (pickRow && pickRow.kind === "window" && targets.length) {
      const from = harness.overlay.workspaceOf(pickRow.address)
      const away = targets.filter(function(t) { return t.workspace !== from })[0]
      const home = targets.filter(function(t) { return t.workspace === from })[0]
      harness.overlay.startPick(false)
      if (!harness.overlay.picking) {
        harness.fail("Shift+Enter on a window didn't ask where to send it")
        return
      }
      if (home) {
        harness.ran = null
        harness.overlay.pickKey(home.key)
        if (harness.ran || !harness.overlay.picking) {
          harness.fail("sending a window to its own workspace did something")
          return
        }
      }
      if (away) {
        harness.overlay.pickKey(away.key.toLowerCase())
        if (!harness.ran || harness.ran.join(" ") !== ["move", pickRow.address, away.workspace, "stay"].join(" ")) {
          harness.fail("sending to " + away.key + " ran " + JSON.stringify(harness.ran))
          return
        }
      }
      // An app is watched for, then launched, and the move follows when asked.
      harness.overlay.setQuery("stuba")
      harness.overlay.startPick(true)
      harness.launched = ""
      if (away) {
        harness.overlay.pickKey(away.key)
        if (harness.launched !== "stubapp.desktop" || harness.ran.slice(0, 4).join(" ") !== ["catch", away.workspace, "follow", "stubapp"].join(" ")) {
          harness.fail("sending an app ran " + JSON.stringify(harness.ran) + ", launched \"" + harness.launched + "\"")
          return
        }
      }
      harness.overlay.picking = null
    }
    harness.overlay.setQuery("")
    console.info("RESULT OK " + groups.length + " groups, " + windows.length + " windows")
    quitTimer.start()
  }

  // Let any delayed callbacks (Qt.callLater) run so their errors show up.
  Timer {
    id: quitTimer
    interval: 300
    onTriggered: Qt.quit()
  }
}
