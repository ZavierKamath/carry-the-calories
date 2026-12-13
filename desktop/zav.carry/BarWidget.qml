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
  onPopupOpenChanged: {
    if (popupOpen && !query.running) {
      totals = null
      query.running = true
    }
  }

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }
  Process {
    id: query
    command: [root.binary, "--summary"]
    stdout: StdioCollector {
      onStreamFinished: {
        if (text.length > 160) return
        try {
          const data = JSON.parse(text)
          if (Number.isFinite(data.calories) && Number.isFinite(data.protein)
              && data.calories >= 0 && data.protein >= 0) root.totals = data
        } catch (_) { root.totals = null }
      }
    }
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰩰" // md-silverware_fork_knife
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
    contentWidth: popup.fittedContentWidth(Style.space(294))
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
      Row {
        width: parent.width
        Button { width: parent.width / 3; text: strings.t("open"); onClicked: root.launch("") }
        Button { width: parent.width / 3; text: strings.t("dictate"); onClicked: root.launch("--dictate") }
        Button { width: parent.width / 3; text: strings.t("recipe"); onClicked: root.launch("--recipe") }
      }
    }
  }
}
