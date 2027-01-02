import QtQuick
import QtQuick.Controls.Basic
import qs.Commons as Commons
import "DockModel.js" as Model

Column {
  id: settings

  required property var dock
  required property string fontFamily
  required property int fontSize
  property int section: 0
  signal chooseApp()
  signal resetRequested()
  signal rowFocused(Item row)
  spacing: 12
  property bool colorEditorOpen: false

  function focusFirstRow() {
    const row = pageLoader.item?.children.find(item => item.keyboardTarget && item.enabled);
    if (row) row.keyboardTarget.forceActiveFocus(Qt.TabFocusReason);
  }
  readonly property int labelWidth: Math.min(width * 0.48, Math.max(210, fontSize * 15))
  readonly property int controlHeight: Math.max(28, fontSize + 14)
  readonly property color quiet: Commons.Util.alpha(Commons.Color.menu.text, 0.68)
  readonly property color outline: Commons.Util.alpha(Commons.Color.menu.border, 0.48)

  component SettingsButton: Button {
    id: button
    hoverEnabled: true
    HoverHandler { cursorShape: Qt.PointingHandCursor }
    Keys.onReturnPressed: button.clicked()
    leftPadding: 10
    rightPadding: 10
    height: settings.controlHeight
    background: Rectangle {
      color: button.hovered || button.down ? Commons.Color.menu.selectedBackground : "transparent"
      border.color: button.visualFocus ? Commons.Color.menu.selectedText : settings.outline
    }
    font.family: settings.fontFamily
    font.pixelSize: settings.fontSize
  }

  component SettingRow: FocusScope {
    id: row
    default property alias controls: line.data
    property Item keyboardTarget
    width: settings.width
    height: Math.max(34, line.implicitHeight + 6)
    opacity: enabled ? 1 : 0.55
    onActiveFocusChanged: if (activeFocus) settings.rowFocused(row)

    function focusNeighbor(direction) {
      const rows = Array.from(parent.children).filter(item => item.keyboardTarget !== undefined && item.enabled && item.visible);
      const next = rows[rows.indexOf(row) + direction];
      if (next && next.keyboardTarget) next.keyboardTarget.forceActiveFocus(Qt.TabFocusReason);
    }

    Keys.onUpPressed: focusNeighbor(-1)
    Keys.onDownPressed: focusNeighbor(1)
    HoverHandler { id: rowHover; enabled: row.enabled }
    Rectangle {
      anchors.fill: parent
      visible: rowHover.hovered || row.activeFocus
      color: Commons.Util.alpha(Commons.Color.menu.text, row.activeFocus ? 0.14 : 0.07)
    }
    Row {
      id: line
      spacing: 6
      anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: 9 }
    }
  }

  component SettingsSwitch: SettingRow {
    id: toggleRow
    required property string label
    property alias checked: toggle.checked
    signal toggled()
    keyboardTarget: toggle

    SettingLabel { text: toggleRow.label }
    Switch {
      id: toggle
      padding: 0
      implicitHeight: 28
      Accessible.name: toggleRow.label
      onToggled: toggleRow.toggled()
      Keys.onLeftPressed: if (checked) { checked = false; toggleRow.toggled(); }
      Keys.onRightPressed: if (!checked) { checked = true; toggleRow.toggled(); }
      HoverHandler { cursorShape: Qt.PointingHandCursor }
      indicator: Rectangle {
        implicitWidth: 28
        implicitHeight: 14
        y: Math.round((toggle.height - height) / 2)
        color: toggle.checked ? Commons.Color.menu.selectedBackground : "transparent"
        border.color: toggle.visualFocus ? Commons.Color.menu.selectedText : settings.outline
        Rectangle {
          x: toggle.checked ? parent.width - width - 3 : 3
          y: 3
          width: 8
          height: 8
          color: toggle.checked ? Commons.Color.menu.selectedText : settings.quiet
        }
      }
    }
  }

  component SettingLabel: Text {
    width: settings.labelWidth - 6
    anchors.verticalCenter: parent.verticalCenter
    elide: Text.ElideRight
    color: Commons.Color.menu.text
    font.family: settings.fontFamily
    font.pixelSize: settings.fontSize
    textFormat: Text.PlainText
  }

  component SettingsSectionLabel: Text {
    width: settings.width
    height: implicitHeight + 4
    color: settings.quiet
    font.family: settings.fontFamily
    font.pixelSize: Math.max(10, settings.fontSize - 2)
    font.bold: true
    textFormat: Text.PlainText
    verticalAlignment: Text.AlignBottom
  }

  component SettingsChoice: SettingRow {
    id: choice
    required property string label
    required property var values
    required property var labels
    required property string selected
    signal chosen(string value)
    keyboardTarget: group.item?.focusButton ?? null

    readonly property int selectedIndex: Math.max(0, values.indexOf(selected))
    function step(direction) {
      chosen(values[(selectedIndex + direction + values.length) % values.length]);
      if (group.item?.focusButton)
        group.item.focusButton.forceActiveFocus();
    }

    Keys.onLeftPressed: step(-1)
    Keys.onRightPressed: step(1)
    SettingLabel { text: choice.label }

    Loader {
      id: group
      width: Math.max(0, parent.width - settings.labelWidth)
      readonly property int buttonGap: 4
      readonly property int buttonPadding: 10
      readonly property var optionWidths: choice.labels.map(label =>
        Math.max(40, Math.ceil(metrics.advanceWidth(label)) + 2 * buttonPadding))
      readonly property int buttonsWidth: optionWidths.reduce((sum, width) => sum + width, 0)
        + Math.max(0, optionWidths.length - 1) * buttonGap
      sourceComponent: choice.values.length <= 5 && buttonsWidth <= width ? buttons : arrows

      FontMetrics {
        id: metrics
        font.family: settings.fontFamily
        font.pixelSize: settings.fontSize
      }

      Component {
        id: buttons
        Row {
          property Item focusButton: options.itemAt(choice.selectedIndex)
          spacing: group.buttonGap
          Repeater {
            id: options
            model: choice.labels
            SettingsButton {
              id: option
              required property int index
              required property string modelData
              readonly property bool selected: choice.selectedIndex === index
              width: group.optionWidths[index]
              Keys.onLeftPressed: choice.step(-1)
              Keys.onRightPressed: choice.step(1)
              Keys.onUpPressed: choice.focusNeighbor(-1)
              Keys.onDownPressed: choice.focusNeighbor(1)
              text: modelData
              Accessible.name: choice.label + ", " + text
              Accessible.checkable: true
              Accessible.checked: selected
              leftPadding: group.buttonPadding
              rightPadding: group.buttonPadding
              contentItem: Text {
                text: option.text
                font: option.font
                color: option.selected ? Commons.Color.menu.selectedText : Commons.Color.menu.text
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
              }
              background: Rectangle {
                color: option.selected || option.hovered || option.down ? Commons.Color.menu.selectedBackground : "transparent"
                border.color: option.selected || option.visualFocus ? Commons.Color.menu.selectedText : settings.outline
              }
              onClicked: choice.chosen(choice.values[index])
            }
          }
        }
      }

      Component {
        id: arrows
        Row {
          property Item focusButton: previous
          spacing: 4
          SettingsButton {
            id: previous
            text: "‹"
            Accessible.name: choice.label + ", previous value"
            onClicked: choice.step(-1)
          }
          SettingLabel {
            width: Math.max(0, group.width - previous.width - next.width - 8)
            horizontalAlignment: Text.AlignHCenter
            text: choice.labels[choice.selectedIndex]
          }
          SettingsButton {
            id: next
            text: "›"
            Accessible.name: choice.label + ", next value"
            onClicked: choice.step(1)
          }
        }
      }
    }
  }

  component SettingSlider: SettingRow {
    id: control
    required property string label
    required property string key
    required property int from
    required property int to
    property int fallback: 0
    property int step: 1
    property string suffix: " px"
    readonly property int committed: settings.dock.committedPreferences[key] ?? fallback
    keyboardTarget: slider
    SettingLabel { text: control.label }

    Slider {
      id: slider
      width: Math.min(240, Math.max(48, parent.width - settings.labelWidth - valueText.width - 16))
      height: 28
      padding: 0
      HoverHandler { cursorShape: Qt.PointingHandCursor }
      Keys.onUpPressed: control.focusNeighbor(-1)
      Keys.onDownPressed: control.focusNeighbor(1)
      background: Rectangle {
        x: slider.handle.width / 2
        y: Math.round((slider.height - height) / 2)
        width: slider.width - slider.handle.width
        height: 2
        color: settings.outline
        Rectangle {
          width: parent.width * slider.visualPosition
          height: parent.height
          color: Commons.Color.menu.selectedText
        }
      }
      handle: Rectangle {
        x: slider.visualPosition * (slider.width - width)
        y: Math.round((slider.height - height) / 2)
        width: slider.visualFocus ? 5 : 3
        height: 12
        color: Commons.Color.menu.selectedText
      }
      from: control.from
      to: control.to
      stepSize: control.step
      value: control.committed
      Accessible.name: control.label

      function commit() {
        const next = Math.round(value);
        if (next !== control.committed)
          settings.dock.save({[control.key]: next});
        else
          settings.dock.clearPreview();
      }

      onMoved: {
        if (pressed)
          settings.dock.preview(control.key, Math.round(value));
        else
          commit();
      }
      onPressedChanged: if (!pressed) commit()
    }

    Text {
      id: valueText
      width: Math.max(64, implicitWidth + 10)
      leftPadding: 10
      anchors.verticalCenter: parent.verticalCenter
      text: Math.round(slider.value) + control.suffix
      color: settings.quiet
      font.family: settings.fontFamily
      font.pixelSize: settings.fontSize
    }
  }

  component ColorField: SettingRow {
    id: field
    required property string label
    required property string key
    required property color themeColor
    readonly property color currentColor: settings.dock.committedPreferences[key] ?? themeColor
    keyboardTarget: swatch

    SettingLabel { text: field.label }
    SettingsButton {
      id: swatch
      text: String(field.currentColor).toUpperCase()
      Accessible.name: "Choose " + field.label.toLowerCase()
      onClicked: colors.open()
      contentItem: Row {
        spacing: 2
        Rectangle {
          width: 18
          height: 18
          anchors.verticalCenter: parent.verticalCenter
          color: field.currentColor
          border.color: settings.outline
        }
        Text {
          text: swatch.text
          font: swatch.font
          color: Commons.Color.menu.text
          anchors.verticalCenter: parent.verticalCenter
        }
      }
    }

    SettingsButton {
      text: "Theme"
      Accessible.name: "Use theme " + field.label.toLowerCase()
      onClicked: settings.dock.save({[field.key]: null})
    }

    ColorPicker {
      id: colors
      initialColor: field.currentColor
      onAboutToShow: settings.colorEditorOpen = true
      onClosed: {
        settings.colorEditorOpen = false;
        if (swatch.visible && swatch.enabled) swatch.forceActiveFocus();
      }
      onAccepted: color => settings.dock.save({[field.key]: color})
    }
  }

  component ColorPicker: Popup {
    id: picker
    required property color initialColor
    signal accepted(string color)
    property real hue: 0
    property real saturation: 0
    property real brightness: 0
    readonly property color selectedColor: Qt.hsva(hue, saturation, brightness, 1)
    readonly property var presets: ["#111827", "#334155", "#CBD5E1", "#F8FAFC",
      "#60A5FA", "#22C55E", "#FBBF24", "#F97316", "#F472B6", "#A78BFA"]

    parent: Overlay.overlay
    anchors.centerIn: parent
    modal: true
    focus: true
    width: Math.min(360, parent.width - 24)
    padding: 14
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

    function select(color) {
      hue = Math.max(0, color.hsvHue);
      saturation = color.hsvSaturation;
      brightness = color.hsvValue;
      hex.text = String(selectedColor).toUpperCase();
    }

    function setComponents(s, v) {
      saturation = Math.max(0, Math.min(1, s));
      brightness = Math.max(0, Math.min(1, v));
      hex.text = String(selectedColor).toUpperCase();
    }

    function applySelection() {
      const color = Model.hexColor(hex.text);
      if (color) {
        accepted(color);
        close();
      }
    }

    onOpened: {
      select(initialColor);
      plane.forceActiveFocus();
    }

    background: Rectangle {
      color: Qt.tint(Commons.Color.background, Commons.Color.menu.background)
      border.color: Commons.Color.menu.border
    }

    contentItem: Column {
      spacing: 10
      Rectangle {
        id: plane
        width: parent.width
        height: 134
        activeFocusOnTab: true
        Accessible.name: "Saturation and brightness"
        color: Qt.hsva(picker.hue, 1, 1, 1)
        Rectangle {
          anchors.fill: parent
          gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: "white" }
            GradientStop { position: 1; color: "transparent" }
          }
        }
        Rectangle {
          anchors.fill: parent
          gradient: Gradient {
            GradientStop { position: 0; color: "transparent" }
            GradientStop { position: 1; color: "black" }
          }
        }
        Rectangle {
          width: 11
          height: 11
          radius: 5
          x: picker.saturation * (parent.width - width)
          y: (1 - picker.brightness) * (parent.height - height)
          color: picker.selectedColor
          border.color: picker.brightness < 0.6 ? "white" : "black"
        }
        Rectangle {
          anchors.fill: parent
          color: "transparent"
          border.color: Commons.Color.menu.selectedText
          visible: plane.activeFocus
        }
        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.CrossCursor
          function updateColor(mouse) { picker.setComponents(mouse.x / width, 1 - mouse.y / height); }
          onPressed: mouse => { plane.forceActiveFocus(); updateColor(mouse); }
          onPositionChanged: mouse => { if (pressed) updateColor(mouse); }
        }
        Keys.onLeftPressed: picker.setComponents(picker.saturation - 0.02, picker.brightness)
        Keys.onRightPressed: picker.setComponents(picker.saturation + 0.02, picker.brightness)
        Keys.onUpPressed: picker.setComponents(picker.saturation, picker.brightness + 0.02)
        Keys.onDownPressed: picker.setComponents(picker.saturation, picker.brightness - 0.02)
      }

      Slider {
        id: hueSlider
        width: parent.width
        from: 0
        to: 1
        stepSize: 0.01
        value: picker.hue
        Accessible.name: "Hue"
        onMoved: {
          picker.hue = value;
          picker.setComponents(picker.saturation, picker.brightness);
        }
        HoverHandler { cursorShape: Qt.PointingHandCursor }
        background: Rectangle {
          x: hueSlider.leftPadding
          y: (hueSlider.height - height) / 2
          width: hueSlider.availableWidth
          height: 8
          gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: "#ff0000" }
            GradientStop { position: 1/6; color: "#ffff00" }
            GradientStop { position: 2/6; color: "#00ff00" }
            GradientStop { position: 3/6; color: "#00ffff" }
            GradientStop { position: 4/6; color: "#0000ff" }
            GradientStop { position: 5/6; color: "#ff00ff" }
            GradientStop { position: 1; color: "#ff0000" }
          }
        }
      }

      Flow {
        width: parent.width
        spacing: 5
        Repeater {
          model: picker.presets
          SettingsButton {
            id: preset
            required property string modelData
            width: 25
            height: 25
            Accessible.name: "Color " + modelData
            background: Rectangle {
              color: preset.modelData
              border.width: preset.hovered || preset.visualFocus ? 2 : 1
              border.color: preset.hovered || preset.visualFocus ? Commons.Color.menu.selectedText : settings.outline
            }
            onClicked: picker.select(Qt.color(modelData))
          }
        }
      }

      Row {
        spacing: 7
        TextField {
          id: hex
          width: 105
          height: settings.controlHeight
          maximumLength: 7
          selectByMouse: true
          font.family: settings.fontFamily
          font.pixelSize: settings.fontSize
          Accessible.name: "Hex color"
          validator: RegularExpressionValidator { regularExpression: /#[0-9a-fA-F]{6}/ }
          onAccepted: picker.applySelection()
          onTextEdited: {
            const color = Model.hexColor(text);
            if (color) picker.select(Qt.color(color));
          }
        }
        SettingsButton { text: "Cancel"; onClicked: picker.close() }
        SettingsButton { text: "Apply"; enabled: hex.acceptableInput; onClicked: picker.applySelection() }
      }
    }
  }

  Loader {
    id: pageLoader
    width: parent.width
    onLoaded: settings.focusFirstRow()
    sourceComponent: [panelPage, iconsPage, behaviorPage, indicatorsPage][settings.section]
  }

  Component {
    id: panelPage
    Column {
      spacing: 2
      SettingsChoice {
        label: "Dock position"
        values: ["bottom", "top", "left", "right"]
        labels: ["Bottom", "Top", "Left", "Right"]
        selected: settings.dock.preferences.position
        onChosen: value => settings.dock.save({position: value})
      }
      ColorField { label: "Background color"; key: "backgroundColor"; themeColor: Commons.Color.background; enabled: settings.dock.preferences.opacity > 0 }
      SettingSlider { label: "Background opacity"; key: "opacity"; from: 0; to: 100; suffix: "%" }
      SettingSlider { label: "Corner radius"; key: "cornerRadius"; from: 0; to: 40; fallback: Math.max(16, Commons.Style.cornerRadius); enabled: settings.dock.preferences.opacity > 0 || settings.dock.preferences.borderEnabled }
      SettingsSectionLabel { text: "Spacing" }
      SettingSlider { label: "Screen edge offset"; key: "bottomOffset"; from: 0; to: 32 }
      SettingSlider {
        label: "Dock padding"
        key: "borderPadding"
        from: 0
        to: 24
        step: 1
        suffix: " px"
      }

      SettingsSwitch {
        label: "Show border"
        checked: settings.dock.preferences.borderEnabled
        onToggled: settings.dock.save({borderEnabled: checked})
      }

      ColorField {
        label: "Border color"
        key: "borderColor"
        themeColor: Commons.Color.foreground
        enabled: settings.dock.preferences.borderEnabled
      }
      SettingSlider { label: "Border width"; key: "borderWidth"; from: 1; to: 8; enabled: settings.dock.preferences.borderEnabled }
      SettingSlider {
        label: "Border opacity"
        key: "borderOpacity"
        from: 0
        to: 100
        suffix: "%"
        enabled: settings.dock.preferences.borderEnabled
      }
    }
  }

  Component {
    id: iconsPage
    Column {
      spacing: 2
      SettingRow {
        keyboardTarget: pickApp
        SettingsButton {
          id: pickApp
          text: "Pin an app…"
          onClicked: settings.chooseApp()
        }
      }
      SettingsSectionLabel { text: "Layout" }
      SettingSlider { label: "Icon size"; key: "iconSize"; from: 32; to: 64 }
      SettingSlider { label: "Icon spacing"; key: "spacing"; from: 0; to: 26 }
      SettingsSwitch { label: "Show Settings icon on dock"; checked: settings.dock.preferences.pinSettings; onToggled: settings.dock.save({pinSettings: checked}) }
      ColorField {
        label: "Separator color"
        key: "separatorColor"
        themeColor: Commons.Color.foreground
        enabled: (settings.dock.preferences.separators || []).length > 0
      }
      SettingSlider {
        label: "Separator width"
        key: "separatorWidth"
        from: 1
        to: 6
        step: 1
        suffix: " px"
        enabled: (settings.dock.preferences.separators || []).length > 0
      }
      SettingSlider {
        label: "Separator opacity"
        key: "separatorOpacity"
        from: 0
        to: 100
        step: 1
        suffix: "%"
        enabled: (settings.dock.preferences.separators || []).length > 0
      }
      SettingsSectionLabel { text: "Magnification" }
      SettingSlider { label: "Magnification"; key: "magnification"; from: 0; to: 100; suffix: "%" }
      SettingSlider {
        label: "Neighbor magnification"
        key: "neighborMagnification"
        from: 0
        to: 50
        suffix: "%"
        enabled: settings.dock.preferences.magnification > 0
      }
    }
  }

  Component {
    id: behaviorPage
    Column {
      spacing: 2
      SettingsSwitch {
        label: "Auto-hide"
        checked: settings.dock.preferences.autoHide
        onToggled: settings.dock.save({autoHide: checked})
      }
      SettingsSwitch {
        label: "Reserve screen space"
        enabled: !settings.dock.preferences.autoHide
        checked: settings.dock.preferences.reserveSpace === true
        onToggled: settings.dock.save({reserveSpace: checked})
      }
      Text {
        text: "Disabled while Auto-hide is enabled."
        visible: settings.dock.preferences.autoHide
        leftPadding: settings.labelWidth + 9
        font.pixelSize: fontSize - 1
        color: Commons.Color.muted
        font.family: settings.fontFamily
      }
      SettingsChoice {
        label: "Hide when"
        values: ["overlap", "workspace"]
        labels: ["On overlap", "Any window"]
        enabled: settings.dock.preferences.autoHide
        selected: settings.dock.preferences.autoHideMode
        onChosen: value => settings.dock.save({autoHideMode: value})
      }
      SettingsSwitch {
        label: "Enable Alt+Tab Window Switcher"
        checked: settings.dock.preferences.switcherEnabled
        onToggled: settings.dock.save({switcherEnabled: checked})
      }
      SettingsSwitch {
        label: "Window previews"
        checked: settings.dock.preferences.previews
        onToggled: settings.dock.save({previews: checked})
      }
      SettingsSwitch {
        label: "Live window previews"
        enabled: settings.dock.preferences.previews
        checked: settings.dock.preferences.livePreviews
        onToggled: settings.dock.save({livePreviews: checked})
      }
      SettingsChoice {
        label: "Preview layout"
        values: ["vertical", "horizontal"]
        labels: ["Column", "Row"]
        selected: settings.dock.preferences.previewLayout
        onChosen: value => settings.dock.save({previewLayout: value})
      }
      SettingsChoice {
        label: "Switcher layout"
        values: ["carousel", "grid"]
        labels: ["Carousel", "Grid"]
        selected: settings.dock.preferences.switcherLayout
        onChosen: value => settings.dock.save({switcherLayout: value})
      }
      SettingSlider {
        label: "Hide delay"
        key: "hideDelay"
        from: 0
        to: 3000
        step: 50
        suffix: " ms"
        enabled: settings.dock.preferences.autoHide
      }
      SettingSlider { label: "Slide duration"; key: "animationDuration"; from: 60; to: 500; step: 5; suffix: " ms"; enabled: settings.dock.preferences.autoHide }
      SettingRow {
        keyboardTarget: reset
        SettingsButton {
          id: reset
          text: "Reset settings…"
          onClicked: settings.resetRequested()
        }
      }
    }
  }

  Component {
    id: indicatorsPage
    Column {
      spacing: 2
      SettingsSectionLabel { text: "Running apps" }
      SettingsChoice {
        label: "Indicator shape"
        values: ["pill", "dot", "line", "square", "hidden"]
        labels: ["Pill", "Dot", "Line", "Square", "Hidden"]
        selected: settings.dock.preferences.indicatorStyle
        onChosen: value => settings.dock.save({indicatorStyle: value})
      }
      SettingSlider {
        label: "Gap from app icon"
        key: "indicatorGap"
        from: 0
        to: 20
        suffix: " px"
        enabled: settings.dock.preferences.indicatorStyle !== "hidden"
      }
      ColorField { label: "Active app color"; key: "activeColor"; themeColor: Commons.Color.accent; enabled: settings.dock.preferences.indicatorStyle !== "hidden" }
      ColorField { label: "Running app color"; key: "runningColor"; themeColor: Commons.Color.foreground; enabled: settings.dock.preferences.indicatorStyle !== "hidden" }
      SettingsSectionLabel { text: "Notifications" }
      SettingsSwitch {
        label: "Unread badges"
        checked: settings.dock.preferences.unreadBadges
        onToggled: settings.dock.save({unreadBadges: checked})
      }
      SettingsSwitch {
        label: "Attention dots"
        checked: settings.dock.preferences.attentionDots
        onToggled: settings.dock.save({attentionDots: checked})
      }
      SettingsSwitch {
        label: "Count notifications for other apps"
        enabled: settings.dock.preferences.unreadBadges || settings.dock.preferences.attentionDots
        checked: settings.dock.preferences.countOtherApps
        onToggled: settings.dock.save({countOtherApps: checked})
      }
    }
  }
}
