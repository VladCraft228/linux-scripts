import QtQuick
import QtQuick.Controls.Basic
import qs.Commons as Commons

Window {
  id: window

  required property var dock
  property var project: ({})
  readonly property bool keyboardSettings: true
  readonly property string aboutVersion: project.version || ""
  property bool pickingApp: false
  property int section: 0
  readonly property var sections: ["Panel", "Icons", "Behavior", "Indicators", "About"]
  readonly property bool showingAbout: section === sections.length - 1
  readonly property color surface: Qt.tint(Commons.Color.background, Commons.Color.menu.background)
  readonly property color fieldSurface: Qt.tint(surface, Commons.Color.menu.selectedBackground)
  readonly property string menuFont: Commons.Style.font.menuFamily || Commons.Style.font.family
  readonly property int bodySize: Commons.Style.font.body || 12

  title: (project.name || "Prychal Dock") + " Settings"
  flags: Qt.Window | Qt.FramelessWindowHint
  width: 680
  height: 560
  minimumWidth: 520
  minimumHeight: 340
  visible: false
  color: surface
  palette {
    window: window.surface
    windowText: Commons.Color.menu.text
    text: Commons.Color.menu.text
    buttonText: Commons.Color.menu.text
    brightText: window.surface
    placeholderText: Commons.Util.alpha(Commons.Color.menu.text, 0.62)
    base: window.fieldSurface
    button: window.fieldSurface
    mid: Commons.Util.alpha(Commons.Color.menu.border, 0.45)
    midlight: Commons.Util.alpha(Commons.Color.menu.text, 0.22)
    light: window.fieldSurface
    dark: Commons.Color.menu.selectedText
    highlight: Commons.Color.menu.selectedText
    highlightedText: window.surface
  }

  onVisibleChanged: {
    if (!visible) {
      dock.clearPreview();
      pickingApp = false;
      resetDialog.close();
    }
  }
  onPickingAppChanged: settingsScroll.contentY = 0
  onSectionChanged: {
    dock.clearPreview();
    settingsScroll.contentY = 0;
  }

  readonly property bool pageShortcuts: !resetDialog.visible && page.item?.colorEditorOpen !== true

  Shortcut {
    sequence: "Ctrl+Tab"
    enabled: window.pageShortcuts && !window.pickingApp
    onActivated: window.section = (window.section + 1) % window.sections.length
  }

  Shortcut {
    sequence: "Ctrl+Shift+Tab"
    enabled: window.pageShortcuts && !window.pickingApp
    onActivated: window.section = (window.section + window.sections.length - 1) % window.sections.length
  }

  Shortcut {
    sequence: "Escape"
    enabled: window.pageShortcuts
    onActivated: {
      if (window.pickingApp)
        window.pickingApp = false;
      else
        window.close();
    }
  }

  Rectangle {
    anchors.fill: parent
    color: "transparent"
    border.width: 1
    border.color: Commons.Color.menu.border
  }

  DockWindowFrame {
    id: chrome
    anchors.fill: parent
    z: 2
    host: window
    onMinimizeRequested: window.dock.minimizeOwnWindow(window)
    onMaximizeRequested: window.dock.maximizeOwnWindow(window)
  }

  Item {
    anchors.fill: parent
    anchors.margins: 20
    anchors.topMargin: chrome.headerHeight + 12

    Row {
      id: brand
      anchors { left: parent.left; right: parent.right; top: parent.top }
      height: 34
      spacing: 9
      ThemeAppIcon {
        source: "prychal-dock.svg"
        width: 30
        height: 30
        sourceSize: Qt.size(60, 60)
        themeAdaptive: true
        tintColor: Commons.Color.menu.selectedText
        anchors.verticalCenter: parent.verticalCenter
      }
      Text {
        text: window.project.name || "Prychal Dock"
        color: Commons.Color.menu.selectedText
        font.family: window.menuFont
        font.pixelSize: window.bodySize
        font.bold: true
        anchors.verticalCenter: parent.verticalCenter
      }
    }

    Item {
      id: header
      anchors { top: brand.bottom; left: parent.left; right: parent.right }
      height: Math.max(40, window.bodySize * 2 + 12)

      Text {
        anchors { left: parent.left; verticalCenter: parent.verticalCenter }
        visible: window.pickingApp
        text: "Pin an application"
        color: window.palette.windowText
        font.family: window.menuFont
        font.pixelSize: Commons.Style.font.heading || 16
      }

      Row {
        anchors.fill: parent
        visible: !window.pickingApp
        spacing: 4

        Repeater {
          model: window.sections

          Button {
            id: navigation
            required property int index
            required property string modelData
            readonly property bool selected: window.section === index
            height: header.height
            width: Math.min((header.width - 4 * (window.sections.length - 1)) / window.sections.length,
              Math.max(82, implicitContentWidth + 22))
            text: modelData
            hoverEnabled: true
            HoverHandler { cursorShape: Qt.PointingHandCursor }
            font.family: window.menuFont
            font.pixelSize: window.bodySize
            onClicked: window.section = index

            background: Rectangle {
              color: navigation.hovered || navigation.visualFocus
                ? Commons.Color.menu.selectedBackground : "transparent"
              Rectangle {
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                height: 2
                color: Commons.Color.menu.selectedText
                visible: navigation.selected || navigation.visualFocus
              }
            }

            contentItem: Text {
              text: navigation.text
              font: navigation.font
              verticalAlignment: Text.AlignVCenter
              horizontalAlignment: Text.AlignHCenter
              elide: Text.ElideRight
              color: navigation.selected || navigation.visualFocus ? Commons.Color.menu.selectedText
                : Commons.Util.alpha(window.palette.windowText, 0.76)
            }
          }
        }
      }

      Rectangle {
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: 1
        color: window.palette.mid
        z: -1
      }
    }

    Flickable {
      id: settingsScroll

      anchors {
        top: header.bottom
        bottom: shortcuts.top
        left: parent.left
        right: parent.right
        topMargin: 14
      }
      clip: true
      contentWidth: width
      contentHeight: page.height
      flickableDirection: Flickable.VerticalFlick
      boundsBehavior: Flickable.StopAtBounds
      ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

      Loader {
        id: page

        width: Math.max(0, settingsScroll.width - 12)
        active: window.visible
        sourceComponent: window.pickingApp ? pickerPage : window.showingAbout ? aboutPage : preferencesPage
        onLoaded: {
          if (window.pickingApp)
            item.focusSearch();
          else if (!window.showingAbout)
            item.focusFirstRow();
        }
      }
    }
    Text {
      id: shortcuts
      anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
      height: 23
      verticalAlignment: Text.AlignBottom
      text: "↑/↓ Rows   ←/→ Adjust   Tab Focus   Ctrl+Tab Tabs   Esc Close"
      elide: Text.ElideRight
      color: Commons.Util.alpha(window.palette.windowText, 0.7)
      font.family: window.menuFont
      font.pixelSize: Commons.Style.font.caption || 11
    }
  }

  Dialog {
    id: resetDialog
    anchors.centerIn: parent
    title: "Reset dock settings?"
    modal: true
    standardButtons: Dialog.Ok | Dialog.Cancel
    font.family: window.menuFont
    font.pixelSize: window.bodySize
    Label { text: "Pinned apps and their order will be kept." }
    onAccepted: window.dock.resetAppearance()
  }

  Component {
    id: preferencesPage
    DockPreferences {
      dock: window.dock
      fontFamily: window.menuFont
      fontSize: window.bodySize
      enabled: window.dock.settingsReady
      section: window.section
      onChooseApp: window.pickingApp = true
      onResetRequested: resetDialog.open()
      onRowFocused: row => {
        const top = row.mapToItem(settingsScroll.contentItem, 0, 0).y;
        if (top < settingsScroll.contentY)
          settingsScroll.contentY = Math.max(0, top);
        else if (top + row.height > settingsScroll.contentY + settingsScroll.height)
          settingsScroll.contentY = Math.min(Math.max(0, settingsScroll.contentHeight - settingsScroll.height),
            top + row.height - settingsScroll.height);
      }
    }
  }

  Component {
    id: aboutPage
    Column {
      spacing: 14

      Label {
        text: window.project.name || "Prychal Dock"
        font.family: window.menuFont
        font.pixelSize: Commons.Style.font.heading || 16
      }

      Label {
        text: window.aboutVersion ? "Version " + window.aboutVersion : "Version unavailable"
        color: Commons.Color.menu.selectedText
        font.family: window.menuFont
        font.pixelSize: window.bodySize
      }

      Label {
        width: parent.width
        text: "An application dock for Omarchy and Hyprland."
        wrapMode: Text.WordWrap
        font.family: window.menuFont
        font.pixelSize: window.bodySize
      }

      Label {
        width: parent.width
        text: "Created by " + (window.project.author || "Vladyslav Havryliuk") + " (VladCraft228)\nLinux Scripts · " + (window.project.license || "MIT") + " License"
        textFormat: Text.PlainText
        wrapMode: Text.WordWrap
        font.family: window.menuFont
        font.pixelSize: window.bodySize
      }

      Button {
        text: "Open GitHub"
        font.family: window.menuFont
        font.pixelSize: window.bodySize
        onClicked: Qt.openUrlExternally("https://github.com/VladCraft228/linux-scripts/tree/main/omarchy/prychal-dock")
      }
    }
  }

  Component {
    id: pickerPage
    DockAppPicker {
      dock: window.dock
      fontFamily: window.menuFont
      fontSize: window.bodySize
      height: settingsScroll.height
      onClose: window.pickingApp = false
    }
  }
}
