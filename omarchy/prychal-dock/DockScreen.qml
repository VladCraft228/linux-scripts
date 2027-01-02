import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons as Commons
import "DockModel.js" as Model

PanelWindow {
  id: panel

  required property var dock
  readonly property var monitor: screen ? Hyprland.monitors.values.find(output => output.name === screen.name) : null
  readonly property var workspace: monitor ? monitor.activeWorkspace : null
  readonly property var visibleWorkspaces: {
    if (!workspace)
      return [];
    const special = monitor.lastIpcObject.specialWorkspace;
    return special && special.id !== 0 ? [workspace.id, special.id] : [workspace.id];
  }
  readonly property int iconSize: dock.preferences.iconSize
  readonly property int displayIconSize: Model.appIconDisplaySize(iconSize)
  readonly property int borderInset: dock.preferences.borderPadding
  readonly property int endInset: dock.preferences.endPadding
  readonly property int indicatorGap: dock.preferences.indicatorGap
  readonly property int launchLift: 9
  readonly property int slotSize: iconSize + dock.preferences.spacing
  readonly property string side: dock.preferences.position
  readonly property bool vertical: side === "left" || side === "right"
  readonly property bool nearEdge: side === "left" || side === "top"
  readonly property bool fullscreen: !!(workspace && workspace.hasFullscreen)
  readonly property bool autoHide: dock.preferences.autoHide
  readonly property bool reservesSpace: !autoHide && dock.preferences.reserveSpace
  readonly property int inset: {
    const reserved = monitor && monitor.lastIpcObject.reserved;
    const index = ["left", "top", "right", "bottom"].indexOf(side);
    return dock.preferences.bottomOffset + (reservesSpace || fullscreen || !reserved ? 0 : (reserved[index] || 0));
  }
  readonly property var dockBounds: Model.edgeRect(side, screen ? screen.width : 0, screen ? screen.height : 0,
    shelf.length, shelf.baseThickness, inset)
  readonly property var visibleClients: monitor && dock.preferences.autoHide && !fullscreen
    ? Model.visibleClients(Hyprland.toplevels.values, visibleWorkspaces, monitor.id) : []
  readonly property bool obstructed: visibleClients.length > 0 && (dock.preferences.autoHideMode === "workspace"
    || Model.dockObstructed(visibleClients, {x: monitor.x + dockBounds.x, y: monitor.y + dockBounds.y,
      width: dockBounds.width, height: dockBounds.height}))
  readonly property bool interacting: edgeHover.hovered || shelfHover.hovered || popoverHover.hovered
    || desktopDrop.containsDrag || gridDrag || dragging
  readonly property bool heldOpen: interacting || (dock.settingsOpen && Hyprland.focusedMonitor === monitor)
  readonly property bool wanted: !autoHide || (fullscreen ? interacting : (!obstructed || heldOpen))
  property bool revealed: true
  readonly property bool dragging: dragKey !== ""
  property string dragKey: ""
  property real dragDistance: 0
  property bool dragInside: false
  property var dragOrder: []
  property string fileHoverKey: ""
  property int dropIndex: -1
  property int gridDropIndex: -1
  property bool gridDrag: false
  readonly property int insertionIndex: gridDrag ? gridDropIndex : dropIndex
  property bool launcherDrop: false
  property string hoverKey: ""
  property int hoverIndex: -1
  property string popupKey: ""
  property string popupMode: ""
  property real popupCenter: vertical ? height / 2 : width / 2
  readonly property var popupApp: dock.apps.find(app => app.key === popupKey) || null

  color: "transparent"
  anchors {
    left: !panel.vertical || panel.side === "left"
    right: !panel.vertical || panel.side === "right"
    top: panel.vertical || panel.side === "top"
    bottom: panel.vertical || panel.side === "bottom"
  }
  implicitWidth: Math.min(screen ? screen.width : 430, 430)
  implicitHeight: Math.min(screen ? screen.height : 385, 385)
  visible: !!screen
  // -1 lets the floating dock draw over reserved edges. A positive zone reserves
  // only the shelf and its gap, independent of the popup surface height.
  exclusiveZone: reservesSpace ? shelf.reservedThickness + dock.preferences.bottomOffset : -1
  WlrLayershell.namespace: "prychal-dock"
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: dragging ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
  Component.onCompleted: revealed = wanted

  mask: Region {
    Region { item: panel.revealed ? shelf : null }
    Region { item: panel.autoHide ? edge : null }
    Region { item: popover.visible && !popover.showLabel ? popover : null }
  }

  function motionDuration(ms) {
    return typeof Commons.Style.duration === "function" ? Commons.Style.duration(ms) : ms;
  }

  onWantedChanged: {
    if (wanted) {
      hideDelay.stop();
      revealed = true;
    } else if (revealed) {
      hideDelay.restart();
    }
  }
  onObstructedChanged: {
    if (autoHide && obstructed && !heldOpen && !fullscreen) {
      hideDelay.stop();
      revealed = false;
    }
  }
  onFullscreenChanged: {
    if (fullscreen && autoHide) {
      finishDrag(false);
      hideDelay.stop();
      closePopup();
      revealed = edgeHover.hovered;
    } else if (wanted) {
      revealed = true;
    }
  }
  onSideChanged: {
    finishDrag(false);
    closePopup();
  }
  onPopupModeChanged: popupScroller.contentY = 0

  function finishDrag(commit) {
    const order = dragOrder;
    const shouldCommit = dragging && commit && dragInside && dock.apps.some(app => app.key === dragKey);
    dragKey = "";
    dragOrder = [];
    dragDistance = 0;
    dragInside = false;
    if (shouldCommit)
      dock.commitOrder(order);
  }

  function checkDrag(point) {
    const local = shelf.mapFromItem(panel.contentItem, point.x, point.y);
    dragInside = shelf.contains(local);
    const axis = vertical ? point.y : point.x;
    const along = appRow.mapFromItem(panel.contentItem, point.x, point.y);
    const target = Math.max(0, Math.min(dragOrder.length - 1,
      Math.floor((vertical ? along.y : along.x) / slotSize)));
    const original = dock.apps.findIndex(app => app.key === dragKey);
    dragDistance = Math.max(-original * slotSize,
      Math.min((dragOrder.length - original - 1) * slotSize, axis - pressAxis));
    if (dragInside)
      dragOrder = Model.moveApp(dragOrder, dragKey, target);
  }

  property real pressAxis: 0

  function updateGridDrag(x, y) {
    if (!screen || !dock.settingsReady)
      return -1;
    gridDrag = true;
    closePopup();
    const bank = Model.edgeRect(side, screen.width, screen.height, shelf.length, shelf.thickness, inset);
    if (x < bank.x || x >= bank.x + bank.width || y < bank.y || y >= bank.y + bank.height) {
      gridDropIndex = -1;
      return -1;
    }
    const local = appRow.mapFromItem(contentItem,
      side === "right" ? x - (screen.width - width) : x,
      side === "bottom" ? y - (screen.height - height) : y);
    gridDropIndex = Math.max(0, Math.min(dock.apps.length,
      Math.round((vertical ? local.y : local.x) / slotSize)));
    return gridDropIndex;
  }

  function clearGridDrag() {
    gridDropIndex = -1;
    gridDrag = false;
  }

  function reveal() {
    hideDelay.stop();
    revealed = true;
    hideDelay.restart();
  }

  function trackFileDrag(event) {
    const paths = Model.localDropPaths(event.urls || []);
    const launches = Model.desktopDropPaths(paths);
    launcherDrop = paths.length > 0 && paths.length === event.urls.length
      && paths.length <= 8 && paths.length === launches.length;
    const point = appRow.mapFromItem(desktopDrop, event.x, event.y);
    const axis = vertical ? point.y : point.x;
    dropIndex = launcherDrop ? Math.max(0, Math.min(dock.apps.length, Math.round(axis / slotSize))) : -1;
    const slot = dock.apps[Math.floor(axis / slotSize)];
    const onShelf = shelf.contains(shelf.mapFromItem(desktopDrop, event.x, event.y));
    const key = !launcherDrop && onShelf && slot && slot.windows.length ? slot.key : "";
    if (key === fileHoverKey)
      return;
    fileHoverKey = key;
    if (key)
      fileHoverDelay.restart();
    else
      fileHoverDelay.stop();
  }

  function clearFileDrag() {
    fileHoverKey = "";
    dropIndex = -1;
    launcherDrop = false;
    fileHoverDelay.stop();
  }

  Timer {
    id: fileHoverDelay
    interval: Model.timings.fileHoverMs
    onTriggered: {
      const app = panel.dock.apps.find(item => item.key === panel.fileHoverKey);
      if (app && app.windows.length) {
        const window = app.windows.find(item => item.screens.includes(panel.screen)) || app.windows[0];
        panel.dock.activate(window, panel.monitor ? panel.monitor.id : -1);
      }
    }
  }

  function closePopup() {
    hoverDelay.stop();
    popupMode = "";
    popupKey = "";
  }

  function popupCoordinate(slot) {
    const center = slot.mapToItem(panel.contentItem, slot.width / 2, slot.height / 2);
    return vertical ? center.y : center.x;
  }

  function openPopup(mode, app, center) {
    popupKey = app ? app.key : "";
    popupCenter = center;
    popupMode = mode;
  }

  function maybeClosePopup() {
    if (!shelfHover.hovered && !popoverHover.hovered) {
      hoverKey = "";
      hoverIndex = -1;
      closePopup();
    }
  }

  Timer {
    id: hideDelay
    interval: panel.dock.preferences.hideDelay
    onTriggered: panel.revealed = panel.wanted
  }

  Timer {
    id: popupGrace
    interval: Model.timings.popupGraceMs
    onTriggered: panel.maybeClosePopup()
  }

  Timer {
    id: hoverDelay
    property string appKey
    property real center
    interval: Model.timings.popupHoverMs
    onTriggered: {
      const app = panel.dock.apps.find(item => item.key === appKey);
      if (app && panel.hoverKey === appKey && shelfHover.hovered) {
        const mode = panel.dock.preferences.previews && app.windows.length ? "preview" : "label";
        panel.openPopup(mode, app, center);
      }
    }
  }

  // Hyprland does not emit continuous coordinates during a floating move.
  // Keep the faster cadence on the focused monitor in overlap mode only.
  Timer {
    interval: panel.visibleClients.some(client => client.lastIpcObject.floating) ? 120 : 700
    running: panel.dock.preferences.autoHideMode === "overlap"
      && Hyprland.focusedMonitor === panel.monitor
      && panel.visibleClients.length > 0
    repeat: true
    onTriggered: Hyprland.refreshToplevels()
  }

  Item {
    id: edge
    readonly property var geometry: Model.edgeRect(panel.side, parent.width, parent.height, shelf.length,
      panel.revealed ? panel.inset + 4 : 4, 0)
    x: geometry.x
    y: geometry.y
    width: geometry.width
    height: geometry.height

    HoverHandler { id: edgeHover }
  }

  Item {
    id: shelf
    readonly property int baseThickness: Model.dockBaseThickness(panel.displayIconSize, panel.borderInset,
      panel.indicatorGap, panel.dock.preferences.indicatorStyle, panel.dock.preferences.innerPadding,
      panel.dock.preferences.hoverPadding)
    readonly property int reservedThickness: Model.reservedDockThickness(panel.displayIconSize,
      panel.dock.preferences.magnification,
      panel.borderInset + Model.dockIndicatorClearance(panel.dock.preferences.indicatorStyle, panel.indicatorGap),
      panel.launchLift, baseThickness)
    readonly property int thickness: Math.max(baseThickness + 31, reservedThickness)
    readonly property int separatorCount: {
      const seps = panel.dock.preferences.separators || [];
      let count = 0;
      const list = panel.dock.apps;
      for (let i = 0; i < list.length; i++) {
        const item = list[i];
        const prev = i > 0 ? list[i - 1] : null;
        if (i > 0 && (seps.includes(item.key) || (prev && seps.includes("after:" + prev.key)))) count++;
      }
      return count;
    }
    readonly property int length: Model.dockLength(panel.vertical ? parent.height : parent.width,
      panel.dock.apps.length, panel.slotSize, panel.endInset, panel.borderInset, 14, separatorCount)
    property real hiddenProgress: panel.revealed ? 0 : 1
    readonly property var geometry: Model.edgeRect(panel.side, parent.width, parent.height, length,
      thickness, panel.inset - hiddenProgress * (thickness + panel.inset))
    width: geometry.width
    height: geometry.height
    x: geometry.x
    y: geometry.y

    Behavior on hiddenProgress {
      NumberAnimation {
        duration: panel.motionDuration(panel.dock.preferences.animationDuration)
        easing.type: Easing.InOutQuad
      }
    }

    HoverHandler {
      id: shelfHover
      onHoveredChanged: if (!hovered) popupGrace.restart()
    }

    Rectangle {
      id: shelfBackground
      readonly property color backgroundTone: panel.dock.preferences.backgroundColor ?? Commons.Color.background
      readonly property color borderTone: panel.dock.preferences.borderColor ?? Commons.Color.foreground
      width: panel.vertical ? shelf.baseThickness : shelf.width
      height: panel.vertical ? shelf.height : shelf.baseThickness
      x: panel.side === "right" ? shelf.width - width : 0
      y: panel.side === "bottom" ? shelf.height - height : 0
      radius: panel.dock.preferences.cornerRadius ?? Math.max(16, Commons.Style.cornerRadius)
      color: Commons.Util.alpha(backgroundTone, panel.dock.preferences.opacity / 100)
      border.width: panel.dock.preferences.borderEnabled ? panel.dock.preferences.borderWidth : 0
      border.color: Commons.Util.alpha(borderTone, panel.dock.preferences.borderOpacity / 100)
    }

    Flickable {
      id: strip
      anchors {
        fill: parent
        leftMargin: panel.vertical ? 0 : panel.borderInset + panel.endInset
        rightMargin: panel.vertical ? 0 : panel.borderInset + panel.endInset
        topMargin: panel.vertical ? panel.borderInset + panel.endInset : 0
        bottomMargin: panel.vertical ? panel.borderInset + panel.endInset : 0
      }
      contentWidth: panel.vertical ? width : appRow.width
      contentHeight: panel.vertical ? appRow.height : height
      boundsBehavior: Flickable.StopAtBounds
      flickableDirection: panel.vertical ? Flickable.VerticalFlick : Flickable.HorizontalFlick
      interactive: panel.vertical ? contentHeight > height : contentWidth > width
      clip: interactive

      WheelHandler {
        onWheel: event => {
          const delta = event.angleDelta.x || event.angleDelta.y;
          if (strip.interactive && delta) {
            if (panel.vertical)
              strip.contentY = Math.max(0, Math.min(strip.contentHeight - strip.height, strip.contentY - delta / 2));
            else
              strip.contentX = Math.max(0, Math.min(strip.contentWidth - strip.width, strip.contentX - delta / 2));
            event.accepted = true;
          }
        }
      }

      Rectangle {
        readonly property real axis: Math.max(1, Math.min((panel.vertical ? strip.height : strip.width) - 2,
          (panel.vertical ? appRow.y - strip.contentY : appRow.x - strip.contentX) + panel.insertionIndex * panel.slotSize))
        parent: strip
        z: 10
        visible: panel.insertionIndex >= 0
        x: panel.vertical ? (strip.width - width) / 2 : axis
        y: panel.vertical ? axis : (strip.height - height) / 2
        width: panel.vertical ? panel.iconSize : 2
        height: panel.vertical ? 2 : panel.iconSize
        radius: 1
        color: Commons.Color.accent
      }

      Grid {
        id: appRow
        columns: panel.vertical ? 1 : Math.max(1, panel.dock.apps.length)
        x: panel.vertical ? 0 : Math.max(0, (strip.width - width) / 2)
        y: panel.vertical ? Math.max(0, (strip.height - height) / 2) : 0

        Repeater {
          model: ScriptModel {
            objectProp: "key"
            values: panel.dock.apps
          }

          Item {
            id: slot
            required property var modelData
            required property int index
            property real pressPosition: 0
            readonly property bool dragged: panel.dragKey === modelData.key
            readonly property int dragTarget: panel.dragOrder.indexOf(modelData.key)
            readonly property real shift: dragged ? panel.dragDistance
              : dragTarget < 0 ? 0 : (dragTarget - index) * panel.slotSize
            Component.onDestruction: if (dragged) panel.finishDrag(false)
            property bool moved: false
            readonly property int distance: panel.hoverIndex < 0 ? 3 : Math.abs(index - panel.hoverIndex)
            readonly property bool active: modelData.settings ? panel.dock.settingsOpen && panel.dock.settingsActive
              : modelData.windows.some(window => window.activated)
            readonly property bool allParked: Model.allWindowsParked(modelData.windows,
              window => panel.dock.isParked(window))
            readonly property var unreadBadge: panel.dock.notificationBadge(modelData)
            readonly property string indicatorStyle: panel.dock.preferences.indicatorStyle
            readonly property int indicatorThickness: Model.indicatorThickness(indicatorStyle, slot.active)
            readonly property int indicatorGap: indicatorStyle === "hidden" ? 0 : panel.indicatorGap
            readonly property var prevApp: index > 0 ? panel.dock.apps[index - 1] : null
            readonly property bool sepBefore: index > 0 && (
              (panel.dock.preferences.separators || []).includes(modelData.key)
              || (prevApp && (panel.dock.preferences.separators || []).includes("after:" + prevApp.key))
            )
            readonly property bool sepAfter: false
            readonly property int sepZone: 14
            readonly property int extraLead: sepBefore ? sepZone : 0
            readonly property int extraTrail: 0
            z: dragged ? 10 : distance < 3 ? 3 - distance : 0
            width: panel.vertical ? strip.width : panel.slotSize + extraLead + extraTrail
            height: panel.vertical ? panel.slotSize + extraLead + extraTrail : strip.height

            HoverHandler {
              id: slotHover
              onHoveredChanged: {
                if (!hovered) {
                  if (panel.hoverKey === slot.modelData.key && panel.popupMode === "label")
                    panel.closePopup();
                  return;
                }
                if (panel.dragging || desktopDrop.containsDrag || panel.popupMode === "menu")
                  return;
                panel.hoverKey = slot.modelData.key;
                panel.hoverIndex = slot.index;
                panel.closePopup();
                hoverDelay.appKey = slot.modelData.key;
                hoverDelay.center = panel.popupCoordinate(slot);
                hoverDelay.restart();
              }
            }

            readonly property int sepLength: Math.max(16, shelf.baseThickness - panel.borderInset * 2 - 14)
            readonly property int sepCrossOffset: panel.vertical
              ? (panel.side === "right" ? (parent.width - shelf.baseThickness) + Math.round((shelf.baseThickness - sepLength) / 2)
                : Math.round((shelf.baseThickness - sepLength) / 2))
              : (panel.side === "bottom" ? (parent.height - shelf.baseThickness) + Math.round((shelf.baseThickness - sepLength) / 2)
                : Math.round((shelf.baseThickness - sepLength) / 2))

            readonly property int sepThickness: panel.dock.preferences.separatorWidth || 1
            readonly property color sepTone: panel.dock.preferences.separatorColor ?? Commons.Color.foreground

            Rectangle {
              visible: slot.sepBefore
              x: panel.vertical ? slot.sepCrossOffset : Math.floor((slot.sepZone - slot.sepThickness) / 2)
              y: panel.vertical ? Math.floor((slot.sepZone - slot.sepThickness) / 2) : slot.sepCrossOffset
              width: panel.vertical ? slot.sepLength : slot.sepThickness
              height: panel.vertical ? slot.sepThickness : slot.sepLength
              radius: slot.sepThickness > 1 ? Math.floor(slot.sepThickness / 2) : 0
              color: Commons.Util.alpha(slot.sepTone, (panel.dock.preferences.separatorOpacity ?? 28) / 100)
            }

            Rectangle {
              visible: slot.sepAfter
              x: panel.vertical ? slot.sepCrossOffset : parent.width - slot.sepZone + Math.floor((slot.sepZone - 1) / 2)
              y: panel.vertical ? parent.height - slot.sepZone + Math.floor((slot.sepZone - 1) / 2) : slot.sepCrossOffset
              width: panel.vertical ? slot.sepLength : 1
              height: panel.vertical ? 1 : slot.sepLength
              color: Commons.Util.alpha(Commons.Color.foreground, 0.28)
            }

            Item {
              x: panel.vertical ? 0 : slot.extraLead
              y: panel.vertical ? slot.extraLead : 0
              width: panel.vertical ? parent.width : panel.slotSize
              height: panel.vertical ? panel.slotSize : parent.height

              transform: Translate {
                x: panel.vertical ? 0 : slot.shift
                y: panel.vertical ? slot.shift : 0
                Behavior on x { enabled: !slot.dragged; NumberAnimation { duration: panel.motionDuration(120) } }
                Behavior on y { enabled: !slot.dragged; NumberAnimation { duration: panel.motionDuration(120) } }
              }

              ThemeAppIcon {
                id: appIcon
                property real lift: 0
                readonly property real offset: panel.nearEdge ? lift : -lift
                readonly property int edgeInset: panel.borderInset + 1
                  + Model.dockIndicatorClearance(slot.indicatorStyle, slot.indicatorGap)
                x: panel.vertical ? (panel.nearEdge ? edgeInset : slot.width - width - edgeInset) + offset
                  : (slot.width - width) / 2
                y: panel.vertical ? (slot.height - height) / 2
                  : (panel.nearEdge ? edgeInset : slot.height - height - edgeInset) + offset
                width: panel.displayIconSize
                height: width
                source: panel.dock.iconFor(slot.modelData)
                themeAdaptive: slot.modelData.settings === true
                tintColor: Commons.Color.menu.selectedText
                sourceSize.width: 96
                sourceSize.height: 96
                fillMode: Image.PreserveAspectFit
                opacity: slot.allParked ? 0.58 : 1
                transformOrigin: ({bottom: Item.Bottom, top: Item.Top, left: Item.Left, right: Item.Right})[panel.side]
                scale: Model.magnifiedScale(slot.distance, panel.dock.preferences.magnification,
                  panel.dock.preferences.neighborMagnification)
                Behavior on scale { NumberAnimation { duration: panel.motionDuration(120); easing.type: Easing.OutCubic } }

                SequentialAnimation on lift {
                  running: !panel.dragging && panel.motionDuration(1) > 0
                    && panel.dock.startingApps.has(slot.modelData.key)
                  loops: Animation.Infinite
                  NumberAnimation { from: 0; to: panel.launchLift; duration: 155; easing.type: Easing.OutQuad }
                  NumberAnimation { to: 0; duration: 245; easing.type: Easing.InQuad }
                  onStopped: appIcon.lift = 0
                }

                Rectangle {
                  anchors { top: parent.top; right: parent.right }
                  z: 4
                  visible: windowCount.text !== ""
                  width: Math.max(height, windowCount.implicitWidth + 8)
                  height: 16
                  radius: height / 2
                  color: Commons.Color.background
                  border.color: Commons.Util.alpha(Commons.Color.foreground, 0.55)

                  Text {
                    id: windowCount
                    anchors.centerIn: parent
                    text: Model.windowCountLabel(slot.modelData.windows.length)
                    color: Commons.Color.foreground
                    font.family: Commons.Style.font.family
                    font.pixelSize: 10
                    font.bold: true
                  }
                }

                Rectangle {
                  anchors { top: parent.top; left: parent.left }
                  z: 5
                  visible: panel.dock.preferences.unreadBadges && slot.unreadBadge.count > 0
                  width: Math.min(panel.iconSize, Math.max(19, unreadCount.implicitWidth + 8))
                  height: 16
                  radius: height / 2
                  color: "#D93644"
                  border.width: 1
                  border.color: Commons.Color.background

                  Text {
                    id: unreadCount
                    anchors.centerIn: parent
                    text: slot.unreadBadge.count > 99 ? "99+" : String(slot.unreadBadge.count)
                    textFormat: Text.PlainText
                    color: "#FFFFFF"
                    font.family: Commons.Style.font.family
                    font.pixelSize: 10
                    font.bold: true
                  }
                }

                Rectangle {
                  anchors { top: parent.top; left: parent.left }
                  z: 5
                  visible: panel.dock.preferences.attentionDots
                    && slot.unreadBadge.urgent
                    && (!panel.dock.preferences.unreadBadges || slot.unreadBadge.count <= 0)
                  width: 8
                  height: 8
                  radius: width / 2
                  color: "#F5A623"
                  border.width: 1
                  border.color: Commons.Color.background
                }

                Rectangle {
                  anchors { bottom: parent.bottom; left: parent.left }
                  z: 5
                  visible: panel.dock.preferences.attentionDots && panel.dock.appUrgent(slot.modelData)
                  width: 8
                  height: 8
                  radius: width / 2
                  color: Commons.Color.urgent
                  border.width: 1
                  border.color: Commons.Color.background
                }
              }

              Rectangle {
                readonly property string style: slot.indicatorStyle
                visible: (slot.modelData.settings || slot.modelData.windows.length > 0) && style !== "hidden"
                readonly property int length: style === "line" ? (slot.active ? 21 : 10)
                  : style === "pill" ? (slot.active ? 17 : 5) : thickness
                readonly property int thickness: slot.indicatorThickness
                width: panel.vertical ? thickness : length
                height: panel.vertical ? length : thickness
                x: panel.vertical
                  ? (panel.nearEdge ? appIcon.x - width - slot.indicatorGap : appIcon.x + appIcon.width + slot.indicatorGap)
                  : (slot.width - width) / 2
                y: panel.vertical ? (slot.height - height) / 2
                  : (panel.nearEdge ? appIcon.y - height - slot.indicatorGap : appIcon.y + appIcon.height + slot.indicatorGap)
                radius: style === "square" || style === "line" ? 0 : thickness / 2
                color: slot.allParked ? "transparent"
                  : slot.active ? (panel.dock.preferences.activeColor ?? Commons.Color.accent)
                    : (panel.dock.preferences.runningColor ?? Commons.Util.alpha(Commons.Color.foreground, 0.55))
                border.width: slot.allParked ? 1 : 0
                border.color: Commons.Util.alpha(panel.dock.preferences.runningColor
                  ?? Commons.Color.foreground, 0.72)
              }
            }

            MouseArea {
              id: iconMouse
              anchors.fill: parent
              acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
              preventStealing: true
              Keys.onEscapePressed: if (slot.dragged) panel.finishDrag(false)
              onPressed: mouse => {
                slot.pressPosition = panel.vertical ? mouse.y : mouse.x;
                slot.moved = false;
              }
              onPositionChanged: mouse => {
                if (slot.modelData.settings)
                  return;
                const position = panel.vertical ? mouse.y : mouse.x;
                if ((pressedButtons & Qt.LeftButton) && !slot.moved && Math.abs(position - slot.pressPosition) > 9) {
                  slot.moved = true;
                  const origin = slot.mapToItem(panel.contentItem,
                    panel.vertical ? mouse.x : slot.pressPosition, panel.vertical ? slot.pressPosition : mouse.y);
                  panel.pressAxis = panel.vertical ? origin.y : origin.x;
                  panel.dragOrder = panel.dock.apps.map(app => app.key);
                  panel.dragKey = slot.modelData.key;
                  panel.hoverIndex = -1;
                  panel.closePopup();
                  iconMouse.forceActiveFocus();
                }
                if (slot.dragged)
                  panel.checkDrag(slot.mapToItem(panel.contentItem, mouse.x, mouse.y));
              }
              onReleased: mouse => {
                if (slot.dragged) {
                  panel.checkDrag(slot.mapToItem(panel.contentItem, mouse.x, mouse.y));
                  panel.finishDrag(true);
                }
              }
              onCanceled: if (slot.dragged) panel.finishDrag(false)
              onWheel: wheel => {
                if (slot.modelData.windows.length < 2)
                  return;
                const delta = wheel.angleDelta.y || wheel.angleDelta.x;
                if (!delta)
                  return;
                panel.dock.cycleAppWindow(slot.modelData, delta > 0 ? -1 : 1,
                  panel.monitor ? panel.monitor.id : -1);
                wheel.accepted = true;
              }
              onClicked: mouse => {
                if (slot.moved)
                  return;
                if (mouse.button === Qt.RightButton) {
                  panel.openPopup("menu", slot.modelData, panel.popupCoordinate(slot));
                } else if (mouse.button === Qt.MiddleButton) {
                  if (slot.modelData.entry)
                    panel.dock.launchEntry(slot.modelData.entry);
                } else {
                  panel.closePopup();
                  panel.dock.primaryClick(slot.modelData, panel.screen, panel.monitor ? panel.monitor.id : -1);
                }
              }
            }
          }
        }
      }
    }
  }

  // The input mask exposes only the edge and the shelf. Expanding this one
  // drop area keeps the drag alive as it crosses the gap between them.
  DropArea {
    id: desktopDrop
    x: panel.revealed ? Math.min(edge.x, shelf.x) : edge.x
    y: panel.revealed ? Math.min(edge.y, shelf.y) : edge.y
    width: panel.revealed ? Math.max(edge.x + edge.width, shelf.x + shelf.width) - x : edge.width
    height: panel.revealed ? Math.max(edge.y + edge.height, shelf.y + shelf.height) - y : edge.height
    enabled: panel.dock.settingsReady
    onEntered: drag => {
      drag.accepted = drag.hasUrls && Model.localDropPaths(drag.urls).length > 0;
      if (drag.accepted) {
        panel.closePopup();
        panel.trackFileDrag(drag);
      }
    }
    onPositionChanged: drag => panel.trackFileDrag(drag)
    onExited: panel.clearFileDrag()
    onDropped: drop => {
      panel.trackFileDrag(drop);
      const before = panel.dock.apps[panel.dropIndex];
      if (panel.launcherDrop
          && panel.dock.addDesktopPins(Model.localDropPaths(drop.urls), before ? before.key : ""))
        drop.accept(Qt.CopyAction);
      panel.clearFileDrag();
    }
  }

  Rectangle {
    id: popover
    readonly property bool showMenu: panel.popupMode === "menu" && panel.popupApp !== null
    readonly property bool showPreview: panel.dock.preferences.previews
      && panel.popupMode === "preview" && panel.popupApp && panel.popupApp.windows.length > 0
    readonly property bool showLabel: panel.popupMode === "label" && panel.popupApp !== null
    readonly property string appName: panel.popupApp ? Model.appLabel(panel.popupApp) : ""
    readonly property int previewWindows: panel.popupApp ? panel.popupApp.windows.length : 0
    readonly property bool previewRow: showPreview && panel.dock.preferences.previewLayout === "horizontal"
    readonly property int visiblePreviewCards: Math.min(4, Math.max(1, previewWindows))
    readonly property real previewWidth: previewRow
      ? Math.min(visiblePreviewCards * 220 + (visiblePreviewCards - 1) * 8 + 14,
          Math.max(0, panel.vertical ? depth : parent.width - 16))
      : 234
    readonly property real hScrollReserve: previewRow && previewWindows > 2
      ? Math.max(12, hScroll.implicitHeight + 2) : 0
    readonly property real contentHeightTarget: showMenu
      ? menuColumn.implicitHeight
      : (previewRow
        ? header.implicitHeight + actions.spacing + actionsRow.implicitHeight + hScrollReserve
        : header.implicitHeight + actions.spacing + actionsColumn.implicitHeight)
    readonly property real depth: Math.max(0, (panel.vertical ? parent.width : parent.height)
      - shelf.thickness - panel.inset + 19)
    visible: panel.revealed && (showLabel || showPreview || showMenu)
    width: Math.min(Math.max(0, panel.vertical ? depth : parent.width - 16),
      showLabel ? Math.min(224, tooltipMetrics.advanceWidth + 20) : showPreview ? popover.previewWidth : 216)
    height: Math.min(panel.vertical ? Math.max(0, parent.height - 16) : depth,
      showLabel ? tooltipText.implicitHeight + 12 : popover.contentHeightTarget + 14)
    x: panel.vertical ? (panel.nearEdge ? shelf.x + shelf.width - 19 : shelf.x + 19 - width)
      : Math.max(8, Math.min(parent.width - width - 8, panel.popupCenter - width / 2))
    y: panel.vertical ? Math.max(8, Math.min(parent.height - height - 8, panel.popupCenter - height / 2))
      : (panel.nearEdge ? shelf.y + shelf.height - 19 : shelf.y + 19 - height)
    color: showMenu ? Commons.Color.menu.background : Commons.Color.background
    radius: showMenu ? 0 : Math.max(12, Commons.Style.cornerRadius)
    border.color: showMenu ? Commons.Color.menu.border : Commons.Util.alpha(Commons.Color.foreground, 0.3)

    HoverHandler {
      id: popoverHover
      enabled: !popover.showLabel
      onHoveredChanged: if (!hovered) popupGrace.restart()
    }

    TextMetrics {
      id: tooltipMetrics
      text: popover.appName
      font: tooltipText.font
    }

    Text {
      id: tooltipText

      anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: 10 }
      visible: popover.showLabel
      text: popover.appName
      textFormat: Text.PlainText
      elide: Text.ElideRight
      horizontalAlignment: Text.AlignHCenter
      color: Commons.Color.foreground
      font.family: Commons.Style.font.family
    }

    Flickable {
      id: popupScroller
      visible: !popover.showLabel
      anchors.fill: parent
      anchors.margins: 7
      clip: true
      contentWidth: popover.previewRow
        ? Math.max(width, actionsRow.implicitWidth)
        : width
      contentHeight: popover.contentHeightTarget
      flickableDirection: popover.previewRow ? Flickable.HorizontalFlick : Flickable.VerticalFlick
      boundsBehavior: Flickable.StopAtBounds
      ScrollBar.vertical: ScrollBar {
        id: vScroll
        policy: popover.previewRow
          ? ScrollBar.AlwaysOff
          : (popover.showPreview && popover.previewWindows > 2 ? ScrollBar.AlwaysOn : ScrollBar.AsNeeded)
      }
      ScrollBar.horizontal: ScrollBar {
        id: hScroll
        policy: popover.previewRow && popover.previewWindows > 2
          ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff
      }

      Column {
        id: actions
        width: popupScroller.width
        spacing: 4

          Text {
            id: header
            width: parent.width
            leftPadding: 5
            visible: popover.showPreview
            text: popover.appName
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: Commons.Color.foreground
            font.family: Commons.Style.font.family
            font.bold: true
          }

          Component {
            id: previewCard
          Rectangle {
            id: card
            required property var modelData
            readonly property var targetWindow: modelData.window
            width: popover.previewRow ? 220
              : Math.min(220, actions.width
                - (popupScroller.contentHeight > popupScroller.height ? 9 : 0))
            height: 120
            radius: 8
            clip: true
            color: Commons.Util.alpha(Commons.Color.foreground, 0.08)
            border.width: 1
            border.color: targetWindow.activated ? Commons.Color.accent
              : Commons.Util.alpha(Commons.Color.foreground, 0.2)

            MouseArea {
              anchors.fill: parent
              onClicked: {
                panel.dock.activate(card.targetWindow, panel.monitor ? panel.monitor.id : -1);
                panel.closePopup();
              }
            }

            Item {
              anchors.fill: parent
              clip: true

              Loader {
                id: capture
                anchors.fill: parent
                active: !card.targetWindow.minimized && !panel.dock.isParked(card.targetWindow)
                  && (popover.previewRow
                    ? card.x < popupScroller.contentX + popupScroller.width
                      && card.x + card.width > popupScroller.contentX
                    : card.y < popupScroller.contentY + popupScroller.height
                      && card.y + card.height > popupScroller.contentY)
                sourceComponent: ScreencopyView {
                  anchors.centerIn: parent
                  captureSource: card.targetWindow
                  constraintSize: Qt.size(330, 120)
                  paintCursor: false
                  id: liveFrame
                  live: panel.dock.preferences.livePreviews && popover.visible
                  property bool readingFrame: false
                  property bool alive: true
                  property var pendingGrab: null
                  readonly property real ratio: sourceSize.width > 0 && sourceSize.height > 0
                    ? sourceSize.width / sourceSize.height
                    : parent.width / Math.max(1, parent.height)
                  width: Math.max(parent.width, parent.height * ratio)
                  height: Math.max(parent.height, parent.width / Math.max(0.01, ratio))

                  Component.onDestruction: {
                    alive = false;
                    pendingGrab = null;
                  }

                  function remember() {
                    if (!alive || !popover.visible || !hasContent || readingFrame || width < 1 || height < 1)
                      return;
                    const window = card.targetWindow;
                    const dock = panel.dock;
                    readingFrame = true;
                    const token = grabToImage(result => {
                      if (!liveFrame || !liveFrame.alive)
                        return;
                      liveFrame.readingFrame = false;
                      liveFrame.pendingGrab = null;
                      if (dock && window)
                        dock.rememberPreview(window, result);
                    }, Qt.size(Math.min(width, 240),
                      Math.min(width, 240) / Math.max(0.01, ratio)));
                    if (token) {
                      pendingGrab = token;
                    } else {
                      readingFrame = false;
                    }
                  }

                  onHasContentChanged: if (hasContent && popover.visible) Qt.callLater(remember)

                  Timer {
                    interval: 1000
                    repeat: true
                    running: liveFrame.alive && popover.visible && liveFrame.live && liveFrame.hasContent
                    onTriggered: liveFrame.remember()
                  }
                }
              }
              Image {
                id: cachedFrame
                anchors.fill: parent
                visible: (!capture.item || !capture.item.hasContent) && status === Image.Ready
                source: !capture.item || !capture.item.hasContent
                  ? panel.dock.previewFrame(card.targetWindow) : ""
                fillMode: Image.PreserveAspectCrop
              }

              ThemeAppIcon {
                anchors.centerIn: parent
                width: Model.appIconDisplaySize(38)
                height: width
                visible: !cachedFrame.visible && (!capture.item || !capture.item.hasContent)
                source: panel.dock.iconFor(panel.popupApp)
                themeAdaptive: panel.popupApp?.settings === true
                tintColor: Commons.Color.menu.selectedText
                fillMode: Image.PreserveAspectFit
              }
            }

            Rectangle {
              id: overlay
              anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
              height: 30
              radius: 4
              color: Commons.Util.alpha(Commons.Color.background, 0.76)
              z: 1

              ThemeAppIcon {
                id: overlayIcon
                anchors { left: parent.left; leftMargin: 6; verticalCenter: parent.verticalCenter }
                width: Model.appIconDisplaySize(20)
                height: width
                source: panel.dock.iconFor(panel.popupApp)
                themeAdaptive: panel.popupApp?.settings === true
                tintColor: Commons.Color.menu.selectedText
                fillMode: Image.PreserveAspectFit
              }

              Text {
                anchors {
                  left: overlayIcon.right
                  leftMargin: 6
                  right: parent.right
                  rightMargin: 6
                  verticalCenter: parent.verticalCenter
                }
                text: card.targetWindow.title || (panel.popupApp ? panel.popupApp.key : "")
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: Commons.Color.foreground
                font.family: Commons.Style.font.family
                font.pixelSize: Commons.Style.font.body
              }
            }

            Rectangle {
              id: borderOverlay
              anchors.fill: parent
              radius: card.radius
              color: "transparent"
              border.width: 1
              border.color: targetWindow.activated ? Commons.Color.accent
                : Commons.Util.alpha(Commons.Color.foreground, 0.2)
              z: 3
            }

            Button {
              id: closeWindow
              z: 2
              hoverEnabled: true
              HoverHandler { cursorShape: Qt.PointingHandCursor }
              anchors { top: parent.top; right: parent.right; margins: 6 }
              width: 28
              height: 28
              text: "×"
              Accessible.name: "Close window"
              font.pixelSize: 20
              focusPolicy: Qt.NoFocus
              contentItem: Text {
                text: closeWindow.text
                color: closeWindow.hovered ? Qt.hsla(0, 0, 1, 1) : Commons.Color.foreground
                font: closeWindow.font
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
              }
              background: Rectangle {
                radius: 5
                color: closeWindow.hovered
                  ? Qt.hsla(0, 0.8, 0.6, 0.9) : Commons.Util.alpha(Commons.Color.background, 0.68)
                border.color: closeWindow.hovered
                  ? Qt.hsla(0, 0.8, 0.6, 1) : Commons.Util.alpha(Commons.Color.foreground, 0.28)
              }
              onClicked: card.targetWindow.close()
            }
          }
          }

          Column {
            id: actionsColumn
            visible: popover.showPreview && !popover.previewRow
            width: parent.width
            spacing: 4
            Repeater {
              model: ScriptModel {
                objectProp: "key"
                values: popover.visible && popover.showPreview && !popover.previewRow
                  ? Model.keyedWindows(panel.popupApp.windows) : []
              }
              delegate: previewCard
            }
          }

          Row {
            id: actionsRow
            visible: popover.showPreview && popover.previewRow
            spacing: 8
            Repeater {
              model: ScriptModel {
                objectProp: "key"
                values: popover.visible && popover.showPreview && popover.previewRow
                  ? Model.keyedWindows(panel.popupApp.windows) : []
              }
              delegate: previewCard
            }
          }

        Column {
          id: menuColumn
          width: parent.width
          visible: popover.showMenu
          spacing: 0

          Repeater {
            model: {
              if (!popover.showMenu)
                return [];
              if (panel.popupMode !== "menu" || !panel.popupApp)
              return [];
            const app = panel.popupApp;
            const items = [];
            const appIdx = panel.dock.apps.findIndex(item => item.key === app.key);
            const isFirst = appIdx <= 0;
            const isLast = appIdx < 0 || appIdx >= panel.dock.apps.length - 1;
            const seps = panel.dock.preferences.separators || [];
            const prevItem = !isFirst ? panel.dock.apps[appIdx - 1] : null;
            const nextItem = !isLast ? panel.dock.apps[appIdx + 1] : null;
            const hasBefore = !isFirst && (seps.includes(app.key) || (prevItem && seps.includes("after:" + prevItem.key)));
            const hasAfter = !isLast && (seps.includes("after:" + app.key) || (nextItem && seps.includes(nextItem.key)));

            function toggleGapBefore() {
              const cleaned = seps.filter(x => x !== app.key && (!prevItem || x !== "after:" + prevItem.key));
              panel.dock.save({ separators: hasBefore ? cleaned : cleaned.concat(app.key) });
            }
            function toggleGapAfter() {
              const cleaned = seps.filter(x => x !== "after:" + app.key && (!nextItem || x !== nextItem.key));
              const target = nextItem ? nextItem.key : ("after:" + app.key);
              panel.dock.save({ separators: hasAfter ? cleaned : cleaned.concat(target) });
            }

            if (app.settings) {
              if (panel.dock.settingsOpen)
                items.push({ label: "Close settings", action: () => panel.dock.closeSettings() });
              if (panel.dock.preferences.pinSettings)
                items.push({ label: "Unpin from dock", action: () => panel.dock.save({ pinSettings: false }) });
              if (!isFirst || !isLast) {
                if (items.length) items.push({ divider: true });
                if (!isFirst)
                  items.push({ label: hasBefore ? "Remove separator before" : "Add separator before", action: toggleGapBefore });
                if (!isLast)
                  items.push({ label: hasAfter ? "Remove separator after" : "Add separator after", action: toggleGapAfter });
              }
              items.push({ divider: true });
              items.push({ label: "Dock settings\u2026", action: () => panel.dock.openSettings() });
              return items;
            }
            if (app.entry) {
              items.push({ label: "Launch new window", action: () => panel.dock.launchEntry(app.entry) });
              for (const desktopAction of app.entry.actions || []) {
                if (desktopAction.name)
                  items.push({ label: desktopAction.name, action: () => desktopAction.execute() });
              }
            }
            if (app.windows.length) {
              if (items.length) items.push({ divider: true });
              items.push({ label: app.windows.length === 1 ? "Close window" : "Close all windows",
                           action: () => app.windows.slice().forEach(window => window.close()) });
            }
            if (items.length) items.push({ divider: true });
            if (app.entry)
              items.push({ label: app.pinned ? "Unpin" : "Pin to dock", action: () => panel.dock.togglePin(app) });
            if (!isFirst) {
              items.push({
                label: hasBefore ? "Remove separator before" : "Add separator before",
                action: toggleGapBefore
              });
            }
            if (!isLast) {
              items.push({
                label: hasAfter ? "Remove separator after" : "Add separator after",
                action: toggleGapAfter
              });
            }
            items.push({ divider: true });
            items.push({ label: "Dock settings\u2026", action: () => panel.dock.openSettings() });
            return items;
          }

          Item {
            id: menuRow
            required property var modelData
            width: actions.width
            height: modelData.divider ? 7 : Math.max(30, menuBtn.implicitHeight)

            Rectangle {
              visible: !!menuRow.modelData.divider
              anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 6; rightMargin: 6 }
              height: 1
              color: Commons.Util.alpha(Commons.Color.menu.border, 0.5)
            }

            Button {
              id: menuBtn
              visible: !menuRow.modelData.divider
              anchors.fill: parent
              leftPadding: 10
              rightPadding: 10
              text: menuRow.modelData.label || ""
              hoverEnabled: true
              font.family: Commons.Style.font.menuFamily || Commons.Style.font.family
              font.pixelSize: Commons.Style.font.body || 12
              background: Rectangle {
                color: menuBtn.hovered || menuBtn.down || menuBtn.visualFocus
                  ? Commons.Color.menu.selectedBackground : "transparent"
                border.width: menuBtn.visualFocus ? 1 : 0
                border.color: Commons.Color.menu.selectedText
              }
              contentItem: Text {
                text: menuBtn.text
                font: menuBtn.font
                color: menuBtn.hovered || menuBtn.down || menuBtn.visualFocus
                  ? Commons.Color.menu.selectedText : Commons.Color.menu.text
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
              }
              onClicked: {
                if (menuRow.modelData.action)
                  menuRow.modelData.action();
                panel.closePopup();
              }
            }
          }
        }
        }
      }
    }
  }
}
