import QtQuick
import QtQuick.Controls as Controls
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// omawayback in the bar: a history icon that turns urgent when the last
// capture failed or none succeeded for a while, with a count of the setup
// changes since you last opened the panel. The panel lists them and opens
// omawayback's own commands in a floating terminal. It only reads
// status.json, which omawayback writes after every capture; anything that
// writes runs in the terminal, where omawayback asks first.
Panel {
  id: root
  moduleName: "omawayback"
  ipcTarget: "omawayback"
  manageIpc: false

  readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/omawayback"
  readonly property string terminal: "omarchy-launch-floating-terminal-with-presentation"

  property var status: null
  property int seen: 0
  property bool seenLoaded: false
  // what the panel lists: the captures after the last look, frozen at open
  property int shownSince: 0
  property real now: Date.now() / 1000

  readonly property string mode: Model.badgeMode(setting("badge", "Setup and /etc"))
  readonly property string health: Model.state(status, now, setting("staleHours", 3))
  readonly property int unseen: seenLoaded ? Model.unseenCount(status, seen, mode) : 0
  readonly property var mergeWaiting: status && status.omarchy ? status.omarchy.merge : []
  readonly property var digest: Model.digest(status, opened ? shownSince : seen, 5)

  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function when(t) {
    if (!t) return strings.t("time.never")
    var d = new Date(t * 1000)
    var loc = Qt.locale(Commons.I18n.formatLocale)
    var today = new Date()
    if (d.toDateString() === today.toDateString()) return d.toLocaleTimeString(loc, "HH:mm")
    return d.toLocaleString(loc, now - t < 6 * 86400 ? "ddd HH:mm" : "yyyy-MM-dd HH:mm")
  }

  function stateText() {
    if (health === "none") return strings.t("state.none")
    if (health === "failed") return strings.t("state.failed")
    if (health === "stale") return strings.t("state.stale").arg(when(status.lastOk))
    return strings.t("state.ok").arg(when(status.lastRun))
  }

  // why the last capture failed, and when one last succeeded
  function failureText() {
    return health === "failed" ? strings.t("state.failedDetail").arg(status.text).arg(when(status.lastOk)) : ""
  }

  function omarchyText(om) {
    if (!om) return ""
    var parts = [strings.t("omarchy.version").arg(om.version)]
    if (om.migrationsPending > 0) parts.push(strings.tn("omarchy.migrations", om.migrationsPending).arg(Commons.I18n.formatNumber(om.migrationsPending)))
    if (om.hyprlandErrors > 0) parts.push(strings.tn("omarchy.errors", om.hyprlandErrors).arg(Commons.I18n.formatNumber(om.hyprlandErrors)))
    return parts.join(" \u00b7 ")
  }

  function tooltip() {
    var parts = [strings.t("title") + ": " + stateText()]
    if (health === "failed") parts.push(failureText())
    if (unseen > 0) parts.push(strings.tn("badge.unseen", unseen).arg(Commons.I18n.formatNumber(unseen)))
    if (mergeWaiting.length > 0) parts.push(strings.tn("merge.waiting", mergeWaiting.length).arg(Commons.I18n.formatNumber(mergeWaiting.length)))
    return parts.join("\n")
  }

  function rowTitle(e) {
    var t = Model.title(e)
    return t.key ? strings.tn(t.key, t.count).arg(Commons.I18n.formatNumber(t.count)) : t.text
  }

  function run(action, commit) {
    var cmd = Model.command(status, action, commit)
    if (cmd === "") return
    Quickshell.execDetached([terminal, cmd])
    close()
  }

  function markSeen() {
    var n = Model.newest(status)
    if (n > seen) {
      seen = n
      seenFile.setText(JSON.stringify({ time: n }) + "\n")
    }
  }

  function loadSeen(text) {
    var t = 0
    try { t = Model.num(JSON.parse(String(text || "{}")).time) } catch (e) { t = 0 }
    seen = t
    seenLoaded = true
    // first run: count from now, not the whole last week (whichever file
    // loads second gets here or to onStatusChanged)
    if (seen === 0 && status) markSeen()
  }

  onOpenedChanged: if (opened) {
    shownSince = seen
    statusFile.reload()
    markSeen()
    Qt.callLater(function() { if (panel.loadedContent) panel.loadedContent.forceActiveFocus() })
  }
  onStatusChanged: {
    // first run: count from now, not the whole last week
    if (seenLoaded && seen === 0 && status) markSeen()
    if (opened) markSeen()
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  FileView {
    id: statusFile
    path: root.stateDir + "/status.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.status = Model.parse(text())
    onLoadFailed: root.status = null
  }

  FileView {
    id: seenFile
    path: root.stateDir + "/seen.json"
    watchChanges: true
    atomicWrites: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.loadSeen(text())
    onLoadFailed: root.loadSeen("")
  }

  // the clock for staleness, and a fallback should a file watch miss a
  // capture's rename into place
  Timer {
    interval: 60000
    running: true
    repeat: true
    onTriggered: { root.now = Date.now() / 1000; statusFile.reload() }
  }

  ShellIpc {
    target: root.ipcTarget
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): string { statusFile.reload(); return "ok" }
    function status(): string { return root.stateText() }
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.mergeWaiting.length > 0 && root.unseen === 0 ? "\u{f062c}" : "\u{f02da}"
    labelText: root.unseen > 0 && !vertical ? Commons.I18n.formatNumber(root.unseen) : ""
    slotSize: Style.bar.iconSlot * (labelText !== "" ? 1.8 : 1)
    active: root.health === "failed" || root.health === "stale"
    dimmed: root.health === "none"
    tooltipText: root.opened ? "" : root.tooltip()
    onPressed: function(b) {
      if (b === Qt.RightButton) root.run("changes")
      else if (b === Qt.MiddleButton) root.run("capture")
      else root.toggle()
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(400))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(560))

    content: PanelKeyCatcher {
      id: keyCatcher
      implicitHeight: column.implicitHeight
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) {
        var k = String(t).toLowerCase()
        if (k === "c") root.run("capture")
        else if (k === "h") root.run("changes")
        else if (k === "s") root.run("show")
        else if (k === "m" && root.mergeWaiting.length > 0) root.run("merge")
        else if (k === "l") root.run("status")
        else if (k === "r") statusFile.reload()
      }

      Flickable {
        id: flick
        anchors.fill: parent
        contentWidth: width
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height
        Controls.ScrollBar.vertical: Controls.ScrollBar { policy: Controls.ScrollBar.AsNeeded }

        Column {
          id: column
          width: flick.width
          spacing: Style.space(12)

          PanelHero {
            width: parent.width
            title: root.status && root.status.host !== "" ? strings.t("titleHost").arg(root.status.host) : strings.t("title")
            meta: root.stateText()
            foreground: root.health === "failed" || root.health === "stale" ? root.urgent : root.foreground
            fontFamily: root.fontFamily
            iconComponent: Component {
              Text {
                textFormat: Text.PlainText
                text: "\u{f02da}"
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.display
              }
            }
          }

          Plain {
            visible: root.health === "failed"
            width: parent.width
            text: root.failureText()
            color: root.urgent
            wrapMode: Text.WordWrap
          }

          Plain {
            visible: root.health === "none"
            width: parent.width
            text: strings.t("state.noneHelp")
            color: root.dim
            wrapMode: Text.WordWrap
          }

          // the captures since the last look, or the last notable ones
          Column {
            visible: root.status !== null
            width: parent.width
            spacing: Style.space(8)

            PanelSectionHeader {
              text: root.digest.isNew ? strings.t("section.since").arg(root.when(root.shownSince)) : strings.t("section.recent")
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Plain {
              visible: root.digest.entries.length === 0 && root.digest.filesOnly === 0
              width: parent.width
              text: strings.t("section.empty")
              color: root.dim
            }

            Repeater {
              model: root.digest.entries
              EntryRow {
                required property var modelData
                width: column.width
                entry: modelData
              }
            }

            Plain {
              visible: root.digest.filesOnly > 0
              width: parent.width
              text: strings.tn("section.filesOnly", root.digest.filesOnly).arg(Commons.I18n.formatNumber(root.digest.filesOnly))
              color: root.dim
              wrapMode: Text.WordWrap
            }
          }

          PanelSeparator {
            visible: root.status !== null
            foreground: root.foreground
          }

          // Omarchy: merges waiting and health, as of the last capture
          Column {
            visible: root.status !== null && root.status.omarchy !== null
            width: parent.width
            spacing: Style.space(4)

            Plain {
              width: parent.width
              visible: root.mergeWaiting.length > 0
              text: strings.tn("merge.waiting", root.mergeWaiting.length).arg(Commons.I18n.formatNumber(root.mergeWaiting.length)) + ": " + root.mergeWaiting.join(", ")
              wrapMode: Text.WordWrap
            }
            Plain {
              width: parent.width
              property var om: root.status ? root.status.omarchy : null
              text: root.omarchyText(om)
              color: om && (om.migrationsPending > 0 || om.hyprlandErrors > 0) ? root.urgent : root.dim
              wrapMode: Text.WordWrap
            }
          }

          Plain {
            visible: root.status !== null
            width: parent.width
            property var s: root.status
            text: s ? strings.t("footer").arg(Commons.I18n.formatNumber(s.captures)).arg(Commons.I18n.formatNumber(Model.days(s, root.now))).arg(Commons.I18n.formatNumber(Model.megabytes(s.bytes))) : ""
            color: root.dim
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }

          Flow {
            width: parent.width
            spacing: Style.space(6)
            ActionButton { label: strings.t("action.capture"); verb: "capture" }
            ActionButton { label: strings.t("action.changes"); verb: "changes"; visible: root.status !== null }
            ActionButton { label: strings.t("action.show"); verb: "show"; visible: root.status !== null && root.status.omarchy !== null }
            ActionButton { label: strings.t("action.merge"); verb: "merge"; visible: root.mergeWaiting.length > 0 }
            ActionButton { label: strings.t("action.log"); verb: "status"; visible: root.status !== null }
          }
        }
      }
    }
  }

  component Plain: Text {
    textFormat: Text.PlainText
    color: root.foreground
    font.family: root.fontFamily
    font.pixelSize: Style.font.bodySmall
  }

  component ActionButton: Button {
    property string label: ""
    property string verb: ""
    text: label
    foreground: root.foreground
    fontFamily: root.fontFamily
    fontSize: Style.font.bodySmall
    bordered: true
    onClicked: root.run(verb)
  }

  // one capture: when, what, the rest of its setup lines and its note; a
  // click opens omawayback diff on it
  component EntryRow: CursorSurface {
    id: row
    property var entry: null
    hasCursor: mouse.containsMouse
    foreground: root.foreground
    implicitHeight: rowColumn.implicitHeight + Style.spacing.rowPaddingX

    MouseArea {
      id: mouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: if (row.entry) root.run("diff", row.entry.commit)
    }

    Column {
      id: rowColumn
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.leftMargin: Style.space(10)
      anchors.rightMargin: Style.space(10)
      spacing: Style.space(1)

      Row {
        width: parent.width
        spacing: Style.space(8)
        Plain {
          id: stamp
          text: row.entry ? root.when(row.entry.time) : ""
          color: root.dim
          font.pixelSize: Style.font.caption
          anchors.baseline: what.baseline
        }
        Plain {
          id: what
          width: parent.width - stamp.implicitWidth - parent.spacing
          text: row.entry ? root.rowTitle(row.entry) : ""
          font.pixelSize: Style.font.body
          elide: Text.ElideRight
        }
      }
      Repeater {
        model: row.entry ? Model.detail(row.entry) : []
        Plain {
          required property var modelData
          width: rowColumn.width
          text: modelData
          color: root.dim
          font.pixelSize: Style.font.caption
          elide: Text.ElideRight
        }
      }
      Plain {
        visible: row.entry !== null && (row.entry.etc + row.entry.files) > 0 && Model.title(row.entry).key === undefined
        width: rowColumn.width
        text: row.entry ? strings.tn("row.files", row.entry.etc + row.entry.files).arg(Commons.I18n.formatNumber(row.entry.etc + row.entry.files)) + (row.entry.paths.length ? ": " + row.entry.paths.slice(0, 3).join(", ") : "") : ""
        color: root.dim
        font.pixelSize: Style.font.caption
        elide: Text.ElideRight
      }
    }
  }
}
