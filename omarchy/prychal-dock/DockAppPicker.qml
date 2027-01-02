pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic
import Quickshell
import qs.Commons as Commons
import "DockModel.js" as Model

Item {
  id: picker

  required property var dock
  property bool pinOnly: true
  property string fontFamily: Commons.Style.font.menuFamily || Commons.Style.font.family
  property int fontSize: Commons.Style.font.body || 12
  readonly property color outline: Commons.Util.alpha(Commons.Color.menu.border, 0.48)

  signal close()

  function focusSearch() { query.forceActiveFocus(); }

  function activate(entry) {
    if (!entry || (pinOnly && !dock.settingsReady))
      return;
    if (pinOnly)
      dock.pinEntry(entry);
    else
      dock.launchEntry(entry);
    close();
  }

  function togglePin(entry) {
    if (entry && dock.settingsReady)
      dock.toggleAppPin(entry);
  }

  function openActions(entry, target, position) {
    if (pinOnly || !entry || !dock.settingsReady)
      return;
    actions.entry = entry;
    const point = target.mapToItem(picker, position?.x ?? target.width / 2, position?.y ?? target.height / 2);
    actions.popup(picker, Math.max(0, Math.min(picker.width - actions.width, point.x)),
      Math.max(0, Math.min(picker.height - actions.implicitHeight, point.y)));
  }

  function moveSelection(step) {
    if (!tiles.count)
      return;
    tiles.currentIndex = Math.max(0, Math.min(tiles.count - 1, tiles.currentIndex + step));
    tiles.positionViewAtIndex(tiles.currentIndex, GridView.Contain);
  }

  component GridButton: Button {
    id: button
    hoverEnabled: true
    font.family: picker.fontFamily
    font.pixelSize: picker.fontSize
    HoverHandler { cursorShape: Qt.PointingHandCursor }
    Keys.onReturnPressed: button.clicked()
    background: Rectangle {
      color: button.hovered || button.down ? Commons.Color.menu.selectedBackground : "transparent"
      border.color: button.visualFocus ? Commons.Color.menu.selectedText : picker.outline
    }
    contentItem: Text {
      text: button.text
      font: button.font
      color: Commons.Color.menu.text
      horizontalAlignment: Text.AlignHCenter
      verticalAlignment: Text.AlignVCenter
    }
  }

  TextField {
    id: query
    anchors { top: parent.top; left: parent.left; right: back.visible ? back.left : parent.right; rightMargin: back.visible ? 8 : 0 }
    height: 34
    placeholderText: "Find an application"
    Accessible.name: placeholderText
    font.family: picker.fontFamily
    font.pixelSize: picker.fontSize
    color: Commons.Color.menu.text
    placeholderTextColor: Commons.Util.alpha(Commons.Color.menu.text, 0.64)
    background: Rectangle {
      color: Commons.Color.menu.selectedBackground
      border.color: query.activeFocus ? Commons.Color.menu.selectedText : picker.outline
    }
    onTextChanged: {
      tiles.currentIndex = tiles.count ? 0 : -1;
      tiles.positionViewAtBeginning();
    }
    onAccepted: picker.activate(tiles.model[tiles.currentIndex])
    Keys.onDownPressed: {
      if (tiles.count) tiles.forceActiveFocus();
    }
    Keys.onEscapePressed: picker.close()
  }

  GridButton {
    id: back
    anchors { top: parent.top; right: parent.right }
    height: query.height
    visible: picker.pinOnly
    text: "Back"
    onClicked: picker.close()
  }

  GridView {
    id: tiles
    anchors { top: query.bottom; topMargin: 10; left: parent.left; right: parent.right; bottom: parent.bottom }
    clip: true
    focus: false
    activeFocusOnTab: true
    keyNavigationEnabled: false
    readonly property int columns: Math.max(1, Math.floor(width / 132))
    cellWidth: Math.floor(width / columns)
    cellHeight: Model.appPickerCellHeight(picker.fontSize)
    model: Model.matchingApps(DesktopEntries.applications.values,
      picker.pinOnly ? picker.dock.preferences.pins : [], query.text)
    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
    Keys.onLeftPressed: picker.moveSelection(-1)
    Keys.onRightPressed: picker.moveSelection(1)
    Keys.onUpPressed: {
      if (currentIndex < columns) query.forceActiveFocus();
      else picker.moveSelection(-columns);
    }
    Keys.onDownPressed: picker.moveSelection(columns)
    Keys.onEscapePressed: picker.close()
    Keys.onReturnPressed: picker.activate(model[currentIndex])
    Keys.onSpacePressed: picker.activate(model[currentIndex])
    Keys.onPressed: event => {
      if (event.key === Qt.Key_Menu || (event.key === Qt.Key_F10 && (event.modifiers & Qt.ShiftModifier))) {
        if (currentItem) picker.openActions(model[currentIndex], currentItem);
        event.accepted = true;
      }
    }

    delegate: Item {
      id: tile
      required property int index
      required property var modelData
      width: tiles.cellWidth
      height: tiles.cellHeight

      GridButton {
        id: app
        anchors {
          top: parent.top; left: parent.left; right: parent.right
          bottom: parent.bottom
          margins: 4
        }
        text: tile.modelData.name
        Accessible.name: tile.modelData.name
        enabled: !picker.pinOnly || picker.dock.settingsReady
        onActiveFocusChanged: if (activeFocus) tiles.currentIndex = tile.index
        onClicked: picker.activate(tile.modelData)
        TapHandler {
          acceptedButtons: Qt.RightButton
          enabled: !picker.pinOnly
          onTapped: picker.openActions(tile.modelData, app, point.position)
        }
        Keys.onPressed: event => {
          if (event.key === Qt.Key_Menu || (event.key === Qt.Key_F10 && (event.modifiers & Qt.ShiftModifier))) {
            picker.openActions(tile.modelData, app);
            event.accepted = true;
          }
        }
        background: Rectangle {
          color: Commons.Util.alpha(Commons.Color.menu.text, app.visualFocus || (tiles.activeFocus && tiles.currentIndex === tile.index)
            ? 0.14 : app.hovered ? 0.07 : 0)
        }
        contentItem: Column {
          spacing: 3
          ThemeAppIcon {
            anchors.horizontalCenter: parent.horizontalCenter
            width: Model.appIconDisplaySize(37)
            height: width
            sourceSize: Qt.size(64, 64)
            source: picker.dock.iconFor(tile.modelData)
            themeAdaptive: tile.modelData.settings === true
            tintColor: Commons.Color.menu.selectedText
            fillMode: Image.PreserveAspectFit
          }
          Text {
            width: parent.width
            text: app.text
            textFormat: Text.PlainText
            font: app.font
            color: Commons.Color.menu.text
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
          }
          Text {
            width: parent.width
            text: picker.dock.appVersion(tile.modelData)
            textFormat: Text.PlainText
            font.family: picker.fontFamily
            font.pixelSize: Math.max(10, picker.fontSize - 2)
            color: Commons.Util.alpha(Commons.Color.menu.text, 0.62)
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            visible: text.length > 0
          }
        }
      }


    }
  }

  Menu {
    id: actions
    property var entry
    width: 150
    padding: 3
    background: Rectangle {
      color: Qt.tint(Commons.Color.background, Commons.Color.menu.background)
      border.color: picker.outline
    }
    MenuItem {
      id: pinAction
      text: actions.entry && picker.dock.preferences.pins.includes(actions.entry.id) ? "Unpin from dock" : "Pin to dock"
      font.family: picker.fontFamily
      font.pixelSize: picker.fontSize
      HoverHandler { cursorShape: Qt.PointingHandCursor }
      background: Rectangle {
        color: Commons.Util.alpha(Commons.Color.menu.text, pinAction.highlighted ? 0.14 : pinAction.hovered ? 0.07 : 0)
      }
      onTriggered: picker.togglePin(actions.entry)
    }
  }

  Text {
    anchors.centerIn: tiles
    visible: tiles.count === 0
    text: "No matching apps"
    font.family: picker.fontFamily
    font.pixelSize: picker.fontSize
    color: Commons.Color.menu.text
  }
}
