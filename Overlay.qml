import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Whereabouts: every open window grouped by workspace, in the Omarchy menu style.
// Toggle with `omarchy-shell shell toggle <plugin id>` (see README for a key
// binding). Data comes from the bundled `window-list` script (JSON);
// Enter/click focuses via `window-list focus`.
// Keys: type to filter windows by app, title, workspace or monitor (every word
// must match); installed apps matching the text are listed under the windows
// ("Open"), from the same search as the Omarchy menu, so Enter launches an app
// when no window matches; so are keybindings whose description matches
// ("Shortcuts", e.g. a closed drop-down), which Enter runs. A digit then text
// searches that workspace, or, when nothing there matches, the whole text
// ("1password"). Shift+Enter on a window or app asks where to send it (a
// workspace key, or S for the scratchpad) and you stay put; Ctrl+Shift+Enter
// does the same and goes with it. 1-9 before any text show one workspace, 0 shows all; ↑↓, Tab or
// Ctrl+J/K move; Enter go; Backspace deletes; Esc clears the text, then the
// workspace filter, then closes.
// Updates live while open: re-reads on any Hyprland event, plus a 1s poll
// because a workspace layout switch (dwindle/scrolling) may not emit one.
// Opens on the focused monitor. Every other monitor gets a dimmed twin that
// closes the overlay on click, so an overlay left open on one screen can't
// silently swallow clicks on another.
Item {
  id: root

  property var shell: null
  property var manifest: null
  // Omarchy's shared app search (DesktopEntries, hidden filters, icons, launch).
  // The shell only hands it to plugins whose manifest kind is "menu".
  readonly property var appLibrary: root.shell ? root.shell.appLibrary : null
  // How many matching apps to offer under the windows.
  readonly property int maxApps: 3
  // How many matching keybindings ("Shortcuts") to offer.
  readonly property int maxBinds: 3
  // Nerd Font keyboard glyph for shortcut rows, by codepoint.
  readonly property string bindIcon: String.fromCodePoint(0xF11C)

  property bool opened: false
  property bool loaded: false
  property string loadError: ""
  property var groups: []
  // Binds window-list found in Omarchy's keybinding cache: {id, keys, desc}.
  property var binds: []
  // Where a window or launched app can be sent: {key, workspace, title, monitor}.
  property var targets: []
  // Set while asking where to send something:
  // {kind: "window"|"app", address, appId, name, workspace (the window's), follow}.
  property var picking: null
  // Desktop entry id -> words its window's class or title will contain, so
  // a sent app's window can be told from any other that opens meanwhile.
  property var appHints: ({})
  // Set by the test harness to a function that takes window-list's
  // arguments, so nothing reaches the real session.
  property var scriptRunner: null
  property string filterKey: ""
  property string query: ""
  // What is being searched: the query, or the workspace digit plus the query
  // when the digit turned out to start a word ("1password").
  property string searchText: ""
  property int selectedIndex: -1
  property string lastRaw: ""
  property bool refreshPending: false
  // Enter pressed before the list arrived: act on it once it has.
  property bool enterPending: false


  // The skeleton's rows for a list area `h` high: a header then three
  // windows, repeated, as many as fit. Each entry is true for a header.
  function skeletonRows(h) {
    var rows = []
    var used = 0
    for (var i = 0; i < 40; i++) {
      var header = i % 4 === 0
      var rowHeight = header ? root.headerRowHeight : root.windowRowHeight
      if (used + rowHeight > h && rows.length > 0) break
      rows.push(header)
      used += rowHeight
    }
    return rows
  }
  // Output the card opens on, chosen from Hyprland's focused monitor on open.
  property string cardScreenName: ""
  // The data script ships next to this file in the plugin folder.
  property string scriptPath: decodeURIComponent(Qt.resolvedUrl("window-list").toString().replace(/^file:\/\//, ""))

  // Same surface tokens as the Omarchy menu, so themes style both alike.
  property color background: Commons.Color.menu.background
  property color foreground: Commons.Color.menu.text
  property color border: Commons.Color.menu.border
  property var borderSpec: Border.surfaceSpec("menu", "border", border, Math.max(1, Style.space(2)))
  property color scrim: Commons.Color.menu.scrim
  property color selectedBackground: Commons.Color.menu.selectedBackground
  property color selectedText: Commons.Color.menu.selectedText
  readonly property int cornerRadius: Style.cornerRadius
  property string fontFamily: Style.font.menuFamily
  property int contentMargin: Style.spacing.panelPadding
  property int contentSpacing: Style.spacing.md

  property int headerRowHeight: Math.max(Style.space(38), Style.font.title + Style.space(16))
  property int windowRowHeight: Math.max(Style.space(40), Style.font.body + Style.spacing.rowPaddingX * 2)
  property int footerHeight: Style.font.caption + Style.space(8)
  property int pickHeight: root.picking ? pickStrip.height + root.contentSpacing : 0
  property int listHeight: 0
  property int searchHeight: root.query ? Style.font.title + Style.space(14) : 0
  property int cardWidth: Math.min(Style.space(620), panel.width - Style.gapsOut * 2)
  property int cardHeight: Math.min(listHeight + footerHeight + contentSpacing + pickHeight + (searchHeight ? searchHeight + contentSpacing : 0)
                                    + contentMargin * 2 + Style.space(8),
                                    panel.height - Style.gapsOut * 2)

  // The ShellScreen called `name`, else the first one, else null.
  function screenNamed(name) {
    var screens = Quickshell.screens
    for (var i = 0; i < screens.length; i++) {
      if (screens[i].name === name) return screens[i]
    }
    return screens.length > 0 ? screens[0] : null
  }

  function open(payloadJson) {
    var monitor = Hyprland.focusedMonitor
    root.cardScreenName = monitor ? String(monitor.name || "") : ""
    root.filterKey = ""
    root.query = ""
    root.picking = null
    root.selectedIndex = -1
    // Optional payload: {"query": "text"} opens with that search typed in.
    try {
      var payload = JSON.parse(payloadJson || "{}")
      if (payload && typeof payload.query === "string") root.query = payload.query
    } catch (e) {}
    // The card shows at once with the last list, faint, until window-list
    // answers (~0.1-0.2s) and the fresh list replaces it. With no last list
    // (first open after a shell restart), placeholder rows stand in.
    root.loaded = false
    root.loadError = ""
    root.lastRaw = ""
    root.enterPending = false
    if (root.groups.length > 0) root.rebuild()
    else if (root.listHeight <= 0) root.listHeight = root.headerRowHeight * 2 + root.windowRowHeight * 4
    root.opened = true
    if (root.appLibrary) root.appLibrary.refreshIcons()
    root.refresh()
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  function close() {
    root.opened = false
  }

  function dismiss() {
    root.opened = false
    root.picking = null
    if (root.shell && typeof root.shell.hide === "function")
      root.shell.hide((root.manifest && root.manifest.id) || "jamesforan.whereabouts")
  }

  function toggle() {
    if (root.opened) root.dismiss()
    else root.open("{}")
  }

  function refresh() {
    if (loader.running) {
      root.refreshPending = true
      return
    }
    loader.collected = ""
    loader.running = true
  }

  function load(raw) {
    if (raw === root.lastRaw) return
    root.lastRaw = raw
    root.loadError = ""
    try {
      var data = JSON.parse(raw)
      root.groups = data.groups || []
      root.binds = data.binds || []
      root.targets = data.targets || []
    } catch (e) {
      root.groups = []
      root.binds = []
      root.targets = []
      root.loadError = "Couldn't list windows"
    }
    root.rebuild()
    root.loaded = true
    if (root.enterPending) {
      root.enterPending = false
      if (root.opened) root.activate(root.selectedIndex)
    }
  }

  // Keeps the cursor on the same window across live refreshes.
  function rebuild() {
    var keepAddress = ""
    if (root.selectedIndex >= 0 && root.selectedIndex < displayModel.count)
      keepAddress = displayModel.get(root.selectedIndex).address
    var keptIndex = -1
    displayModel.clear()
    var height = 0
    var firstWindow = -1
    var currentWindow = -1
    var filterKey = root.filterKey
    var text = root.query
    var words = root.wordsOf(text)
    // A digit then text searches that workspace, unless nothing there matches:
    // then the digit was the start of the text ("1password").
    if (filterKey && words.length && !root.anyWindowMatches(filterKey, words)) {
      text = filterKey + text
      words = root.wordsOf(text)
      filterKey = ""
    }
    root.searchText = text
    for (var g = 0; g < root.groups.length; g++) {
      var group = root.groups[g]
      if (filterKey && group.key !== filterKey) continue
      var windows = group.windows || []
      if (words.length) {
        windows = windows.filter(function(win) { return root.windowMatches(win, group, words) })
        if (windows.length === 0) continue
      }
      displayModel.append({
        kind: "header", key: group.key || "", shortcut: group.shortcut || "", title: group.title || "",
        monitor: group.monitor || "", layout: group.layout || "", current: !!group.current,
        empty: !!group.empty, onScreen: true,
        icon: "", app: "", windowTitle: "", winState: "", address: "", appId: "", appIcon: ""
      })
      height += root.headerRowHeight
      for (var w = 0; w < windows.length; w++) {
        var win = windows[w]
        if (firstWindow < 0) firstWindow = displayModel.count
        if (group.current && currentWindow < 0) currentWindow = displayModel.count
        if (keepAddress && win.address === keepAddress) keptIndex = displayModel.count
        displayModel.append({
          kind: "window", key: "", shortcut: "", title: "", monitor: "", layout: "", current: false, empty: false,
          onScreen: win.onScreen !== false,
          icon: win.icon || "", app: win.app || "", windowTitle: win.title || "",
          winState: win.state || "", address: win.address || "", appId: "",
          // A web app's launcher icon (window-list's appIcon), drawn instead of the globe.
          appIcon: win.appIcon && root.appLibrary ? String(root.appLibrary.iconSource(win.appIcon) || "") : ""
        })
        height += root.windowRowHeight
      }
    }
    // Keybindings whose description matches: drop-downs that aren't open,
    // and things that aren't apps at all (1Password Quick Access).
    var binds = words.length ? root.matchingBinds(words) : []
    if (binds.length) {
      displayModel.append({
        kind: "header", key: "", shortcut: "", title: "Shortcuts", monitor: "", layout: "",
        current: false, empty: false, onScreen: true,
        icon: "", app: "", windowTitle: "", winState: "", address: "", appId: "", appIcon: ""
      })
      height += root.headerRowHeight
      for (var b = 0; b < binds.length; b++) {
        var bind = binds[b]
        var bindAddress = "bind:" + bind.id
        if (firstWindow < 0) firstWindow = displayModel.count
        if (keepAddress && bindAddress === keepAddress) keptIndex = displayModel.count
        displayModel.append({
          kind: "bind", key: "", shortcut: "", title: "", monitor: "", layout: "", current: false, empty: false,
          onScreen: true, icon: root.bindIcon, app: bind.desc, windowTitle: "", winState: bind.keys,
          address: bindAddress, appId: bind.id, appIcon: ""
        })
        height += root.windowRowHeight
      }
    }
    // Installed apps matching the text, after the windows: a new window of
    // something already open, or the way to start something that isn't.
    var apps = words.length ? root.matchingApps(text) : []
    if (apps.length) {
      displayModel.append({
        kind: "header", key: "", shortcut: "", title: "Open", monitor: "", layout: "",
        current: false, empty: false, onScreen: true,
        icon: "", app: "", windowTitle: "", winState: "", address: "", appId: "", appIcon: ""
      })
      height += root.headerRowHeight
      for (var a = 0; a < apps.length; a++) {
        var appRow = apps[a]
        // Rows are matched across refreshes by address, so give apps one too.
        var appAddress = "app:" + appRow.id
        if (firstWindow < 0) firstWindow = displayModel.count
        if (keepAddress && appAddress === keepAddress) keptIndex = displayModel.count
        displayModel.append({
          kind: "app", key: "", shortcut: "", title: "", monitor: "", layout: "", current: false, empty: false,
          onScreen: true, icon: "", app: appRow.name, windowTitle: appRow.subtext, winState: "",
          address: appAddress, appId: appRow.id, appIcon: appRow.icon
        })
        height += root.windowRowHeight
      }
    }
    if (displayModel.count === 0) height = root.windowRowHeight * 2
    root.listHeight = height
    var kept = keptIndex >= 0
    // While searching, Enter should take the best (first) match.
    root.selectedIndex = kept ? keptIndex : (words.length ? firstWindow : (currentWindow >= 0 ? currentWindow : firstWindow))
    if (kept) return
    Qt.callLater(function() {
      if (root.selectedIndex >= 0) list.positionViewAtIndex(root.selectedIndex, ListView.Contain)
      else list.positionViewAtBeginning()
    })
  }

  function wordsOf(text) {
    return text.toLowerCase().split(/\s+/).filter(function(w) { return w })
  }

  // Every typed word has to appear in the app, title, workspace or monitor.
  function windowMatches(win, group, words) {
    var hay = [win.app, win.title, group.title, group.monitor].join(" ").toLowerCase()
    return words.every(function(w) { return hay.indexOf(w) !== -1 })
  }

  function anyWindowMatches(key, words) {
    return root.groups.some(function(group) {
      return group.key === key && (group.windows || []).some(function(win) {
        return root.windowMatches(win, group, words)
      })
    })
  }

  // Up to maxBinds keybindings whose description has every word, those
  // starting with the first word first.
  function matchingBinds(words) {
    var hits = root.binds.filter(function(bind) {
      var desc = String(bind.desc || "").toLowerCase()
      return bind.id && words.every(function(w) { return desc.indexOf(w) !== -1 })
    })
    var starts = hits.filter(function(bind) { return String(bind.desc).toLowerCase().indexOf(words[0]) === 0 })
    var rest = hits.filter(function(bind) { return String(bind.desc).toLowerCase().indexOf(words[0]) !== 0 })
    return starts.concat(rest).slice(0, root.maxBinds)
  }

  // Up to maxApps installed apps for `text`, ranked as the Omarchy menu ranks
  // them, one per name (a web app can have two launchers called the same),
  // leaving out apps that already have a window.
  // Empty when the shell gave us no app library.
  function matchingApps(text) {
    if (!root.appLibrary) return []
    var rows = []
    try {
      rows = root.appLibrary.sortedEntries(text) || []
    } catch (e) {
      return []
    }
    var out = []
    var names = {}
    for (var i = 0; i < rows.length && out.length < root.maxApps; i++) {
      var entry = rows[i] && rows[i].entry
      var id = entry ? String(entry.id || "") : ""
      if (!id) continue
      var name = String(root.appLibrary.entryName(entry) || id)
      if (names[name.toLowerCase()]) continue
      names[name.toLowerCase()] = true
      var hints = root.hintsFor(entry, name)
      root.appHints[id] = hints
      // Already open: its window is listed above, Enter goes there.
      if (root.hasWindowFor(hints)) continue
      out.push({
        id: id,
        name: name,
        subtext: String(root.appLibrary.entrySubtext(entry) || ""),
        icon: String(root.appLibrary.iconSource(entry.icon) || "")
      })
    }
    return out
  }

  // For tests: the rows as built, without reaching into the ListView.
  function rowCount() { return displayModel.count }
  function rowAt(index) { return index >= 0 && index < displayModel.count ? displayModel.get(index) : null }

  // Whether an open window's class contains one of an app's hints.
  function hasWindowFor(hints) {
    return root.groups.some(function(group) {
      return (group.windows || []).some(function(win) {
        var cls = String(win.class || "")
        return cls && hints.some(function(h) { return cls.indexOf(h) !== -1 })
      })
    })
  }

  // Name, desktop id, StartupWMClass, and an --app-id/--class or web app
  // host from the command line ("youtube.com" in chrome-youtube.com__-Default).
  function hintsFor(entry, name) {
    var hints = [name, String(entry.id || "").replace(/\.desktop$/, ""), String(entry.startupClass || "")]
    var exec = String(entry.execString || "")
    var flag = exec.match(/--(?:app-id|class)[= ]["']?([^"'\s]+)/)
    if (flag) hints.push(flag[1])
    var url = exec.match(/https?:\/\/(?:www\.)?([^\/"'\s]+)/)
    if (url) hints.push(url[1])
    return hints.map(function(h) { return h.toLowerCase() })
      .filter(function(h, i, all) { return h.length >= 3 && all.indexOf(h) === i })
  }

  function setFilter(key) {
    root.filterKey = key
    root.rebuild()
  }

  function setQuery(text) {
    root.query = text
    root.selectedIndex = -1
    root.rebuild()
  }

  function move(delta) {
    var count = displayModel.count
    if (count === 0) return
    var i = root.selectedIndex
    for (var step = 0; step < count; step++) {
      i = (i + delta + count) % count
      var kind = displayModel.get(i).kind
      if (kind === "window" || kind === "app" || kind === "bind") {
        root.selectedIndex = i
        list.positionViewAtIndex(i, ListView.Contain)
        return
      }
    }
  }

  function activate(index) {
    if (index < 0 || index >= displayModel.count) return
    var row = displayModel.get(index)
    if (row.kind === "app" && row.appId && root.appLibrary) {
      var appId = row.appId
      var name = row.app
      root.dismiss()
      root.appLibrary.launch(appId, name)
      return
    }
    if (row.kind === "bind" && row.appId) {
      var keys = row.appId
      root.dismiss()
      root.runScript(["run", keys])
      return
    }
    if (row.kind !== "window" || !row.address) return
    root.dismiss()
    root.runScript(["focus", row.address])
  }

  function runScript(args) {
    if (root.scriptRunner) root.scriptRunner(args)
    else Quickshell.execDetached([root.scriptPath].concat(args))
  }

  // The workspace (name) the window at `address` is on, from the last list.
  function workspaceOf(address) {
    for (var g = 0; g < root.groups.length; g++) {
      var windows = root.groups[g].windows || []
      for (var w = 0; w < windows.length; w++) {
        if (windows[w].address === address) return root.groups[g].workspace || ""
      }
    }
    return ""
  }

  // Shift+Enter: ask where to send the selected window or app. A shortcut
  // that launches an app counts as an app; any other shortcut just runs.
  function startPick(follow) {
    if (root.selectedIndex < 0 || root.selectedIndex >= displayModel.count) return
    var row = displayModel.get(root.selectedIndex)
    if (row.kind === "bind") {
      var bind = root.bindById(row.appId)
      if (bind && bind.opens) {
        root.picking = { kind: "bind", address: "", appId: bind.id, name: bind.desc, workspace: "",
                         follow: follow, hints: bind.hints || [] }
      } else {
        root.activate(root.selectedIndex)
      }
      return
    }
    if (row.kind === "window" && row.address) {
      root.picking = { kind: "window", address: row.address, appId: "", name: row.app,
                       workspace: root.workspaceOf(row.address), follow: follow }
    } else if (row.kind === "app" && row.appId && root.appLibrary) {
      root.picking = { kind: "app", address: "", appId: row.appId, name: row.app, workspace: "", follow: follow }
    }
  }

  function bindById(id) {
    for (var i = 0; i < root.binds.length; i++) {
      if (root.binds[i].id === id) return root.binds[i]
    }
    return null
  }

  function pickKey(text) {
    if (!root.picking || !text) return false
    for (var i = 0; i < root.targets.length; i++) {
      var target = root.targets[i]
      if (String(target.key).toLowerCase() === text.toLowerCase()) {
        root.sendTo(target)
        return true
      }
    }
    return false
  }

  function sendTo(target) {
    var pick = root.picking
    if (!pick || !target || target.workspace === pick.workspace) return
    var how = pick.follow ? "follow" : "stay"
    root.dismiss()
    if (pick.kind === "window") {
      root.runScript(["move", pick.address, target.workspace, how])
    } else if (pick.kind === "bind") {
      // Same as an app: watch for its window, then run the shortcut.
      if (pick.hints.length) root.runScript(["catch", target.workspace, how].concat(pick.hints))
      root.runScript(["run", pick.appId])
    } else {
      // Watch for the app's window first, then launch it. Only a new window
      // matching the app's hints is moved; with none, nothing is.
      root.runScript(["catch", target.workspace, how].concat(root.appHints[pick.appId] || []))
      root.appLibrary.launch(pick.appId, pick.name)
    }
  }

  ListModel { id: displayModel }

  Process {
    id: loader
    property string collected: ""
    command: [root.scriptPath]
    stdout: SplitParser {
      onRead: function(data) { loader.collected += data + "\n" }
    }
    onExited: function(exitCode) {
      if (root.refreshPending) {
        root.refreshPending = false
        Qt.callLater(root.refresh)
      }
      if (exitCode !== 0) {
        root.groups = []
        root.lastRaw = ""
        root.enterPending = false
        root.loadError = "window-list failed (exit " + exitCode + ")"
        root.rebuild()
        root.loaded = true
      } else {
        root.load(loader.collected)
      }
    }
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (root.opened) debounce.restart()
    }
  }

  Timer {
    id: debounce
    interval: 60
    onTriggered: root.refresh()
  }


  Timer {
    interval: 1000
    repeat: true
    running: root.opened && root.loaded
    onTriggered: root.refresh()
  }

  PanelWindow {
    id: panel
    visible: root.opened
    screen: root.screenNamed(root.cardScreenName)
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    WlrLayershell.namespace: "whereabouts"
    WlrLayershell.layer: WlrLayer.Overlay
    // Prime with Exclusive so the overlay takes the keyboard even from an app
    // that constrained the pointer, then settle on OnDemand: while a layer is
    // Exclusive, Hyprland routes every click on every output to it, so the
    // dismiss twins below would never see one. Same approach as Omarchy's
    // KeyboardPanel.
    property bool focusPrimed: false
    WlrLayershell.keyboardFocus: focusPrimed ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.Exclusive
    exclusionMode: ExclusionMode.Ignore

    onVisibleChanged: {
      focusPrimed = false
      if (visible) keyCatcher.forceActiveFocus()
    }
    onBackingWindowVisibleChanged: if (backingWindowVisible && visible) focusPrime.restart()

    Timer {
      id: focusPrime
      interval: 75
      onTriggered: if (panel.visible) panel.focusPrimed = true
    }

    Rectangle {
      anchors.fill: parent
      color: root.scrim
    }

    MouseArea {
      anchors.fill: parent
      onClicked: root.dismiss()
    }

    BorderSurface {
      id: card
      width: root.cardWidth
      height: root.cardHeight
      radius: root.cornerRadius
      anchors.centerIn: parent
      color: root.background
      borderSpec: root.borderSpec
      padding: root.contentMargin

      MouseArea { anchors.fill: parent; onClicked: {} }

      Item {
        id: keyCatcher
        anchors.fill: parent
        focus: true

        Keys.priority: Keys.BeforeItem
        Keys.onPressed: function(event) {
          var k = event.key
          var mods = event.modifiers
          var ctrl = (mods & Qt.ControlModifier) !== 0
          var text = event.text || ""
          var enter = k === Qt.Key_Return || k === Qt.Key_Enter
          if (root.picking) {
            // Asking where to send it: a target's key sends, Esc goes back.
            if (k === Qt.Key_Escape || k === Qt.Key_Backspace) root.picking = null
            else root.pickKey(text)
            event.accepted = true
            return
          }
          if (enter && !root.loaded) {
            // Nothing to act on yet: Enter waits for the list, ⇧Enter is dropped.
            if (!(mods & Qt.ShiftModifier)) root.enterPending = true
            event.accepted = true
            return
          }
          if (enter && (mods & Qt.ShiftModifier)) {
            root.startPick(ctrl)
          } else if (k === Qt.Key_Escape) {
            if (root.query) root.setQuery("")
            else if (root.filterKey) root.setFilter("")
            else root.dismiss()
          } else if (k === Qt.Key_Backspace) {
            if (root.query) root.setQuery(root.query.slice(0, -1))
            else root.setFilter("")
          } else if (k === Qt.Key_Down || (k === Qt.Key_Tab && !(mods & Qt.ShiftModifier)) || (ctrl && (k === Qt.Key_J || k === Qt.Key_N))) {
            root.move(1)
          } else if (k === Qt.Key_Up || k === Qt.Key_Backtab || (ctrl && (k === Qt.Key_K || k === Qt.Key_P))) {
            root.move(-1)
          } else if (k === Qt.Key_Return || k === Qt.Key_Enter) {
            root.activate(root.selectedIndex)
          } else if (!root.query && !ctrl && k >= Qt.Key_1 && k <= Qt.Key_9) {
            root.setFilter(String(k - Qt.Key_0))
          } else if (!root.query && !ctrl && k === Qt.Key_0) {
            root.setFilter("")
          } else if (text && !(mods & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))
                     && text.charCodeAt(0) >= 32 && !(text === " " && !root.query)) {
            root.setQuery(root.query + text)
          } else {
            return
          }
          event.accepted = true
        }
      }

      Column {
        anchors.fill: parent
        anchors.topMargin: card.contentTopInset
        anchors.rightMargin: card.contentRightInset
        anchors.bottomMargin: card.contentBottomInset
        anchors.leftMargin: card.contentLeftInset
        spacing: root.contentSpacing

        // What you've typed, shown once you start typing.
        Item {
          visible: root.query !== ""
          width: parent.width
          height: root.searchHeight

          Text {
            textFormat: Text.PlainText
            anchors.left: parent.left
            anchors.leftMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            text: "\u203a  " + (root.searchText || root.query) + "\u258f"
            color: root.selectedText
            font.family: root.fontFamily
            font.pixelSize: Style.font.title
            font.bold: true
          }
        }

        Item {
          width: parent.width
          height: parent.height - root.footerHeight - root.contentSpacing - root.pickHeight
                  - (root.searchHeight ? root.searchHeight + root.contentSpacing : 0)

          // Placeholder rows on the first open, while window-list runs.
          Column {
            id: skeleton
            anchors.fill: parent
            clip: true
            opacity: root.loaded ? 0 : 1
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

            Repeater {
              model: root.opened && !root.loaded && root.groups.length === 0 ? root.skeletonRows(skeleton.height) : []

              delegate: Item {
                id: bone
                required property int index
                required property bool modelData
                width: skeleton.width
                height: modelData ? root.headerRowHeight : root.windowRowHeight
                opacity: 0.12

                Rectangle {
                  visible: bone.modelData
                  anchors.left: parent.left
                  anchors.leftMargin: Style.space(8)
                  anchors.bottom: parent.bottom
                  anchors.bottomMargin: Style.space(8)
                  width: parent.width * (0.26 + ((bone.index * 37) % 17) / 100)
                  height: Math.round(Style.font.title * 0.75)
                  radius: height / 2
                  color: root.foreground
                }

                Rectangle {
                  id: boneIcon
                  visible: !bone.modelData
                  anchors.left: parent.left
                  anchors.leftMargin: Style.space(14)
                  anchors.verticalCenter: parent.verticalCenter
                  width: Style.font.body
                  height: width
                  radius: Style.space(4)
                  color: root.foreground
                }

                Rectangle {
                  visible: !bone.modelData
                  anchors.left: boneIcon.right
                  anchors.leftMargin: Style.space(14)
                  anchors.verticalCenter: parent.verticalCenter
                  width: (parent.width - Style.space(60)) * (0.38 + ((bone.index * 53) % 40) / 100)
                  height: Math.round(Style.font.body * 0.6)
                  radius: height / 2
                  color: root.foreground
                }
              }
            }
          }

          ListView {
            id: list
            anchors.fill: parent
            opacity: root.loaded ? 1 : 0.3
            Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
            model: displayModel
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            delegate: Item {
              id: row
              required property int index
              required property string kind
              required property string key
              required property string shortcut
              required property string title
              required property string monitor
              required property string layout
              required property bool onScreen
              required property bool current
              required property bool empty
              required property string icon
              required property string app
              required property string windowTitle
              required property string winState
              required property string address
              required property string appId
              required property string appIcon

              readonly property bool isHeader: kind === "header"
              readonly property bool hasCursor: !isHeader && index === root.selectedIndex
              // A dialog can block its app while hidden, so it stands out in the
              // accent colour and is never dimmed.
              readonly property bool isDialog: kind === "window" && winState === "dialog"

              width: ListView.view.width
              height: isHeader ? root.headerRowHeight : root.windowRowHeight

              // Workspace header: "Workspace 4 · Laptop · scrolling · current", its shortcut on the right.
              Item {
                visible: row.isHeader
                anchors.fill: parent
                opacity: row.empty ? 0.45 : 1

                Text {
                  id: headerTitle
                  textFormat: Text.PlainText
                  anchors.left: parent.left
                  anchors.leftMargin: Style.space(8)
                  anchors.bottom: parent.bottom
                  anchors.bottomMargin: Style.space(6)
                  text: row.title
                  color: row.current ? root.selectedText : root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.title
                  font.bold: true
                }

                Text {
                  textFormat: Text.PlainText
                  anchors.left: headerTitle.right
                  anchors.baseline: headerTitle.baseline
                  text: [row.monitor, row.layout, row.empty ? "empty" : "", row.current ? "current" : ""].filter(function(s) { return s }).map(function(s) { return "  ·  " + s }).join("")
                  color: root.foreground
                  opacity: 0.55
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                }

                Text {
                  textFormat: Text.PlainText
                  anchors.right: parent.right
                  anchors.rightMargin: Style.space(12)
                  anchors.baseline: headerTitle.baseline
                  text: row.shortcut
                  color: root.foreground
                  opacity: 0.45
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                }
              }

              // Window row: icon, "App · title", state on the right. Dimmed when the
              // window isn't visible (behind a full-width window or scrolled off-screen).
              // App rows ("Open" section) reuse it: image icon, "Name · description".
              BorderSurface {
                visible: !row.isHeader
                opacity: row.onScreen || row.hasCursor || row.isDialog ? 1 : 0.45
                anchors.fill: parent
                radius: root.cornerRadius
                color: row.hasCursor ? root.selectedBackground : "transparent"
                borderSpec: Border.none()

                Image {
                  id: rowImage
                  visible: row.appIcon !== "" && status === Image.Ready
                  source: row.appIcon
                  width: Style.font.iconLarge
                  height: Style.font.iconLarge
                  sourceSize.width: width * 2
                  sourceSize.height: height * 2
                  fillMode: Image.PreserveAspectFit
                  asynchronous: true
                  anchors.centerIn: iconText
                }

                Text {
                  id: iconText
                  textFormat: Text.PlainText
                  text: rowImage.visible ? "" : row.icon
                  color: row.hasCursor ? root.selectedText : root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.iconLarge
                  width: Style.space(36)
                  horizontalAlignment: Text.AlignHCenter
                  anchors.left: parent.left
                  anchors.leftMargin: Style.space(22)
                  anchors.verticalCenter: parent.verticalCenter
                }

                Text {
                  id: stateText
                  textFormat: Text.PlainText
                  text: row.winState
                  color: row.hasCursor ? root.selectedText : root.foreground
                  opacity: 0.55
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  anchors.right: parent.right
                  anchors.rightMargin: Style.space(12)
                  anchors.verticalCenter: parent.verticalCenter
                }

                Text {
                  textFormat: Text.PlainText
                  text: row.windowTitle ? row.app + "  ·  " + row.windowTitle : row.app
                  color: row.hasCursor || row.isDialog ? root.selectedText : root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body
                  elide: Text.ElideRight
                  anchors.left: iconText.right
                  anchors.leftMargin: Style.space(10)
                  anchors.right: stateText.left
                  anchors.rightMargin: Style.space(12)
                  anchors.verticalCenter: parent.verticalCenter
                }

                MouseArea {
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  // Only real mouse movement moves the cursor; a live refresh that
                  // redraws a row under a resting pointer must not steal it.
                  onPositionChanged: root.selectedIndex = row.index
                  onClicked: root.activate(row.index)
                }
              }
            }
          }

          Text {
            textFormat: Text.PlainText
            anchors.centerIn: parent
            visible: displayModel.count === 0 && root.loaded
            text: root.loadError || (root.query ? "Nothing matches \u201c" + (root.searchText || root.query) + "\u201d"
              : root.filterKey ? "Workspace " + root.filterKey + " is empty" : "No open windows")
            color: root.foreground
            opacity: 0.7
            font.family: root.fontFamily
            font.pixelSize: Style.font.title
          }
        }

        // Where to send it: one chip per target, its key first. The window's
        // own workspace is dimmed and does nothing.
        Column {
          id: pickStrip
          visible: root.picking !== null
          width: parent.width
          spacing: Style.space(8)

          Text {
            textFormat: Text.PlainText
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: !root.picking ? ""
              : (root.picking.kind === "window" ? "Move " : "Open ") + root.picking.name
                + (root.picking.kind === "window" ? " to" : " on")
                + (root.picking.follow ? "  (and go there)" : "  (you stay here)")
            color: root.selectedText
            elide: Text.ElideRight
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            font.bold: true
          }

          Flow {
            width: parent.width
            spacing: Style.space(8)

            Repeater {
              model: root.picking ? root.targets : []

              delegate: BorderSurface {
                id: chip
                required property var modelData
                readonly property bool here: root.picking !== null && modelData.workspace === root.picking.workspace
                width: chipText.implicitWidth + Style.space(20)
                height: chipText.implicitHeight + Style.space(12)
                radius: root.cornerRadius
                color: chipMouse.containsMouse && !here ? root.selectedBackground : "transparent"
                borderSpec: root.borderSpec
                opacity: here ? 0.35 : 1

                Text {
                  id: chipText
                  textFormat: Text.PlainText
                  anchors.centerIn: parent
                  // "2   Dell", or the title when there is no monitor to name; a
                  // keyless target (another monitor, per-monitor workspaces) brings
                  // its own label, "Dell 2".
                  text: chip.modelData.label || (chip.modelData.key + "   " + (chip.modelData.monitor || chip.modelData.title))
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                }

                MouseArea {
                  id: chipMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: chip.here ? Qt.ArrowCursor : Qt.PointingHandCursor
                  onClicked: root.sendTo(chip.modelData)
                }
              }
            }
          }
        }

        Text {
          textFormat: Text.PlainText
          width: parent.width
          height: root.footerHeight
          horizontalAlignment: Text.AlignHCenter
          text: !root.loaded && !root.query
            ? "Looking around…"
            : root.picking
            ? "Key or click to send   ·   Esc back"
            : root.query
            ? "↑↓ move   ·   Enter go or open   ·   ⇧Enter send   ·   Esc clear"
            : root.filterKey
            ? "0 or Esc show all   ·   type to search   ·   Enter go   ·   ⇧Enter send"
            : "Type to search   ·   1–9 workspace   ·   Enter go   ·   ⇧Enter send   ·   Esc close"
          color: root.foreground
          opacity: 0.45
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
        }
      }
    }
  }

  // One dimmed, click-to-close window on every monitor the card isn't on.
  // Keyboard focus None: it must catch the pointer without taking the
  // keyboard from the card when the cursor merely crosses onto its output.
  Variants {
    model: root.opened ? Quickshell.screens : []

    delegate: Component {
      PanelWindow {
        required property var modelData

        screen: modelData
        visible: root.opened && root.cardScreenName !== "" && modelData.name !== root.cardScreenName
        anchors { top: true; bottom: true; left: true; right: true }
        color: "transparent"
        WlrLayershell.namespace: "whereabouts-dismiss"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        exclusionMode: ExclusionMode.Ignore

        Rectangle {
          anchors.fill: parent
          color: root.scrim
        }

        MouseArea {
          anchors.fill: parent
          acceptedButtons: Qt.AllButtons
          onPressed: root.dismiss()
        }
      }
    }
  }
}
