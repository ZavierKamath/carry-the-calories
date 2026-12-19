import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "zav.carry"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight
  property bool popupOpen: false
  property var totals: null
  property bool refreshFailed: false
  readonly property string binary: Quickshell.env("HOME") + "/.local/bin/carry"

  function close() { popupOpen = false }
  function launch(option) {
    close()
    Quickshell.execDetached(option ? [binary, "--compact", option]
                                   : ["omarchy-launch-or-focus", "^carry$", "--", binary, "--compact"])
  }
  function amount(value) {
    const rounded = Math.round(value * 10) / 10
    return Commons.I18n.formatNumber(rounded, Number.isInteger(rounded) ? 0 : 1)
  }
  function diaryDay() {
    const now = new Date()
    if (now.getHours() < 4) now.setDate(now.getDate() - 1)
    return Qt.formatDate(now, "yyyy-MM-dd")
  }
  function validAmounts(row) {
    return Number.isFinite(row.calories) && row.calories >= 0
        && Number.isFinite(row.protein) && row.protein >= 0
  }
  function refresh(text) {
    try {
      if (text.length > 4096) return false
      const data = JSON.parse(text)
      if (data.day !== diaryDay() || !validAmounts(data)
          || !Array.isArray(data.recent) || data.recent.length > 3
          || !data.recent.every(log => validAmounts(log)
              && typeof log.name === "string" && log.name.length <= 240
              && /^\d{4}-\d{2}-\d{2}$/.test(log.day))) return false
      if (JSON.stringify(data) !== JSON.stringify(totals)) totals = data
      return true
    } catch (_) { return false }
  }
  onPopupOpenChanged: {
    if (!popupOpen) return
    if (totals && totals.day !== diaryDay()) totals = null
    if (!query.running) query.running = true
  }

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }
  Process {
    id: query
    command: [root.binary, "--summary"]
    stdout: StdioCollector {
      onStreamFinished: root.refreshFailed = !root.refresh(text)
    }
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    iconComponent: Image {
      source: "file://" + Quickshell.env("HOME") + "/.local/share/icons/hicolor/1024x1024/apps/carry.png"
      sourceSize: Qt.size(96, 96)
      fillMode: Image.PreserveAspectFit
      mipmap: true
    }
    tooltipText: strings.t("title")
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) root.launch("")
      else root.popupOpen = !root.popupOpen
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(336))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)
    Column {
      id: column
      width: parent.width
      spacing: Style.space(8)
      component Label: Text {
        textFormat: Text.PlainText
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }
      Label { text: strings.t("today"); font.bold: true }
      Label {
        visible: !root.totals
        text: strings.t(query.running ? "loading" : "failure")
        width: parent.width
        wrapMode: Text.WordWrap
      }
      Row {
        visible: !!root.totals
        spacing: Style.space(14)
        Label {
          font.pixelSize: Style.font.subtitle
          color: Commons.Color.accent
          text: root.totals ? strings.t("calories").arg(root.amount(root.totals.calories)) : ""
        }
        Label {
          font.pixelSize: Style.font.subtitle
          text: root.totals ? strings.t("protein").arg(root.amount(root.totals.protein)) : ""
        }
      }
      Label {
        visible: !!root.totals && root.totals.recent.length > 0
        text: strings.t("recent")
        font.bold: true
      }
      Repeater {
        model: root.totals ? root.totals.recent : []
        delegate: Row {
          required property var modelData
          leftPadding: Style.space(12)
          width: column.width
          spacing: Style.space(8)
          Label {
            width: parent.width - parent.leftPadding - macros.width - parent.spacing
            elide: Text.ElideRight
            maximumLineCount: 1
            text: {
              const name = modelData.name.replace(/\s+/g, " ").trim()
              if (!root.totals || modelData.day === root.totals.day) return name
              const date = new Date(modelData.day + "T12:00:00")
              return date.toLocaleDateString(Qt.locale(Commons.I18n.formatLocale), "MMM d") + "  " + name
            }
          }
          Label {
            id: macros
            text: strings.t("macros").arg(root.amount(modelData.calories)).arg(root.amount(modelData.protein))
          }
        }
      }
      Label {
        visible: !!root.totals && root.refreshFailed
        text: strings.t("cached")
      }
      Row {
        width: parent.width
        Button { width: parent.width / 3; text: strings.t("open"); onClicked: root.launch("") }
        Button { width: parent.width / 3; text: strings.t("dictate"); onClicked: root.launch("--dictate") }
        Button { width: parent.width / 3; text: strings.t("recipe"); onClicked: root.launch("--recipe") }
      }
    }
  }
}
