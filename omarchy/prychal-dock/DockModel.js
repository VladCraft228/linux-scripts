const timings = Object.freeze({
  settingsSaveMs: 300,
  launchTimeoutMs: 5000,
  launchFailureGraceMs: 350,
  popupHoverMs: 350,
  popupGraceMs: 240,
  fileHoverMs: 550,
  hideDelayDefaultMs: 550
});

function normalizeId(value) {
  return typeof value === "string" ? value.trim().toLowerCase().replace(/\.desktop$/, "") : "";
}

function normalizeLauncherAppId(value) {
  if (typeof value !== "string")
    return "";
  let id = value.trim();
  if (id.startsWith("application://"))
    id = id.slice("application://".length);
  if (id.endsWith(".desktop"))
    id = id.slice(0, -".desktop".length);
  return id.toLowerCase();
}

function launcherMatchIds(app) {
  if (!app || typeof app !== "object")
    return [];
  const entry = app.entry || {};
  const candidates = [
    app.key,
    entry.id,
    entry.startupWMClass,
    entry.startupWmClass
  ];
  for (const window of app.windows || []) {
    candidates.push(window.appId, window.class, window.lastIpcObject?.class);
  }
  const ids = [];
  for (const candidate of candidates) {
    if (typeof candidate !== "string")
      continue;
    const raw = candidate.trim().toLowerCase();
    const normalized = normalizeLauncherAppId(candidate);
    if (raw)
      ids.push(raw);
    if (normalized)
      ids.push(normalized);
  }
  return Array.from(new Set(ids));
}

function appMatchesLauncherId(appId, app) {
  const id = normalizeLauncherAppId(appId);
  return !!id && launcherMatchIds(app).includes(id);
}

function integer(value, fallback, min, max) {
  return Number.isInteger(value) ? Math.max(min, Math.min(max, value)) : fallback;
}

function hexColor(value) {
  return typeof value === "string" && /^#[0-9a-f]{6}$/i.test(value) ? value.toUpperCase() : null;
}

function settings(value, initialPins) {
  const input = value && typeof value === "object" ? value : {};
  const ids = Array.isArray(input.pins) ? input.pins : initialPins;
  const pins = Array.from(new Set(ids.filter(id =>
    typeof id === "string" && /^[A-Za-z0-9_.-]{1,200}$/.test(id)
  ))).slice(0, 64);
  const iconSize = integer(input.iconSize, 44, 32, 64);
  const borderPadding = integer(input.borderPadding, 0, 0, 24);
  const autoClearance = Math.max(0, iconSize - appIconDisplaySize(iconSize));
  return {
    pins,
    iconSize,
    endPadding: 0,
    borderPadding,
    innerPadding: 0,
    hoverPadding: Math.min(40, autoClearance),
    indicatorGap: integer(input.indicatorGap, 3, 0, 20),
    spacing: integer(input.spacing, 9, 0, 26),
    position: ["bottom", "top", "left", "right"].includes(input.position) ? input.position : "bottom",
    bottomOffset: integer(input.bottomOffset ?? input.edgeOffset, 6, 0, 32),
    pinSettings: input.pinSettings !== false,
    separators: Array.isArray(input.separators) ? input.separators.filter(x=>typeof x==="string") : [],
    separatorWidth: integer(input.separatorWidth, 1, 1, 6),
    separatorColor: hexColor(input.separatorColor),
    separatorOpacity: integer(input.separatorOpacity, 28, 0, 100),
    opacity: integer(input.opacity, 85, 0, 100),
    backgroundColor: hexColor(input.backgroundColor),
    borderEnabled: input.borderEnabled !== false,
    borderColor: hexColor(input.borderColor),
    borderWidth: integer(input.borderWidth, 1, 1, 8),
    borderOpacity: integer(input.borderOpacity, 24, 0, 100),
    activeColor: hexColor(input.activeColor),
    runningColor: hexColor(input.runningColor),
    indicatorStyle: ["pill", "dot", "line", "square", "hidden"].includes(input.indicatorStyle)
      ? input.indicatorStyle : "pill",
    cornerRadius: Number.isInteger(input.cornerRadius) ? integer(input.cornerRadius, 16, 0, 40) : null,
    magnification: integer(input.magnification, 55, 0, 100),
    neighborMagnification: integer(input.neighborMagnification, 16, 0, 50),
    hideDelay: integer(input.hideDelay, timings.hideDelayDefaultMs, 0, 3000),
    animationDuration: integer(input.animationDuration, 135, 60, 500),
    autoHide: input.autoHide !== false,
    reserveSpace: input.reserveSpace === true,
    autoHideMode: input.autoHideMode === "workspace" ? "workspace" : "overlap",
    previews: input.previews !== false,
    livePreviews: input.livePreviews === true,
    previewLayout: ["vertical", "horizontal"].includes(input.previewLayout)
      ? input.previewLayout : "vertical",
    switcherLayout: ["carousel", "grid"].includes(input.switcherLayout) ? input.switcherLayout : "carousel",
    switcherEnabled: input.switcherEnabled === true,
    unreadBadges: input.unreadBadges !== false,
    attentionDots: input.attentionDots !== false,
    countOtherApps: input.countOtherApps !== false
  };
}

function windowSelector(address) {
  const hex = String(address || "").replace(/^0x/i, "");
  return /^[0-9a-f]{1,16}$/i.test(hex) ? "address:0x" + hex : "";
}

function maximizeWindowCommand(address) {
  const selector = windowSelector(address);
  return selector ? `hl.dsp.window.fullscreen({ mode = "maximized", action = "toggle", window = "${selector}" })` : "";
}

// Resolve focus and workspace inside Hyprland. The titlebar may target its own
// window before Wayland reports the click's focus change.
function lowerFloatingSiblingsLua() {
  // Hyprland 0.57.2 does not visually lift a fullscreen:1 window above
  // allowedOverFullscreen floating windows via alter_zorder("top") alone.
  // Lowering unpinned floating siblings top-to-bottom drops them behind
  // while preserving their relative z-order.
  return `local current = hl.get_window(selector) or window
      local currentWs = current and current.workspace
      local maximized = current and (current.fullscreen == 1 or (parked and restoreInternal == 1))
      if currentWs and not currentWs.special and maximized and type(hl.get_windows) == "function" then
        local all = hl.get_windows() or {}
        for i = #all, 1, -1 do
          local other = all[i]
          if other.address ~= current.address
              and other.workspace and other.workspace.id == currentWs.id
              and other.floating and not other.pinned then
            local otherSel = tostring(other.address)
            if not otherSel:match("^address:") then otherSel = "address:" .. otherSel end
            hl.dispatch(hl.dsp.window.alter_zorder({ mode = "bottom", window = otherSel }))
          end
        end
      end`;
}

function windowClickCommand(address, monitorId, toggleMinimize, forceMinimize = false) {
  const selector = windowSelector(address);
  if (!selector)
    return "";
  const monitor = Number.isInteger(monitorId) && monitorId >= 0
    ? `hl.get_monitor("${monitorId}")` : "hl.get_active_monitor()";

  return `function()
    local function click()
      local selector = "${selector}"
      local window = hl.get_window(selector)
      if not window or not window.workspace then return end
      local workspace = window.workspace
      local active = hl.get_active_window()

      local restoreInternal, restoreClient, restoreTag
      for _, tag in ipairs(window.tags or {}) do
        local internal, client = tag:match("^prychal%-fullscreen%-([1-3])%-([0-3])%*?$")
        if internal then
          restoreInternal, restoreClient = tonumber(internal), tonumber(client)
          restoreTag = "prychal-fullscreen-" .. internal .. "-" .. client
          break
        end
      end
      local parked = workspace.name == "special:minimized"
      if parked then
        if ${forceMinimize === true} then return end
        local monitor = ${monitor} or hl.get_active_monitor()
        local target = monitor and monitor.active_workspace
        if not target then return end
        local moved = hl.dispatch(hl.dsp.window.move({ workspace = target, follow = true, window = selector }))
        if moved and moved.ok == false then return moved end
      elseif not workspace.special and (${forceMinimize === true}
          or (${toggleMinimize === true} and active and active.address == window.address)) then
        if restoreTag then
          hl.dispatch(hl.dsp.window.tag({ tag = "-" .. restoreTag, window = selector }))
        end
        local internal, client = window.fullscreen, window.fullscreen_client
        local moved = hl.dispatch(hl.dsp.window.move({ workspace = "special:minimized", follow = false, window = selector }))
        if moved and moved.ok == false then return moved end
        if window.workspace and window.workspace.name == "special:minimized"
            and (internal == 1 or internal == 2 or internal == 3) and type(client) == "number" then
          hl.dispatch(hl.dsp.window.tag({
            tag = "+prychal-fullscreen-" .. internal .. "-" .. client, window = selector }))
        end
        local focused = hl.get_active_window()
        if not focused or focused.address ~= window.address then return moved end
        return hl.dispatch(hl.dsp.focus({ workspace = workspace }))
      end

      local focused = hl.dispatch(hl.dsp.focus({ window = selector }))
      if focused and focused.ok == false then return focused end
      local raised = hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = selector }))
      if parked and restoreTag then
        if window.fullscreen ~= restoreInternal or window.fullscreen_client ~= restoreClient then
          local result = hl.dispatch(hl.dsp.window.fullscreen_state({
            internal = restoreInternal, client = restoreClient, action = "set", window = selector }))
          if result and result.ok == false then return result end
        end
        hl.dispatch(hl.dsp.window.tag({ tag = "-" .. restoreTag, window = selector }))
      end
      ${lowerFloatingSiblingsLua()}
      return raised
    end

    if type(hl.get_config) ~= "function" then return click() end
    local temporary, original = {}, {}
    local noWarps = hl.get_config("cursor:no_warps")
    if noWarps == false then
      original.no_warps, temporary.no_warps = false, true
    end
    for _, key in ipairs({"warp_on_change_workspace", "warp_on_monitor_change", "warp_on_toggle_special"}) do
      local value = hl.get_config("cursor:" .. key)
      if type(value) == "number" and value > 0 then
        original[key], temporary[key] = value, 0
      end
    end
    if next(temporary) == nil then return click() end

    hl.config({ cursor = temporary })
    local ok, result = pcall(click)
    hl.config({ cursor = original })
    if not ok then error(result, 0) end
    return result
  end`.replace(/\n\s*/g, " ");
}

function switcherEntries(apps, recent, focused) {
  const entries = [];
  for (const app of apps) {
    for (const window of app.windows)
      entries.push({ key: window, app, window });
  }
  const rank = new Map(recent.map((window, index) => [window, index + 1]));
  if (focused)
    rank.set(focused, 0);
  return entries.sort((a, b) => (rank.get(a.window) ?? Infinity) - (rank.get(b.window) ?? Infinity));
}

function nextWindow(windows, focused, direction) {
  if (!windows.length)
    return null;
  const index = windows.indexOf(focused);
  const start = index < 0 ? (direction > 0 ? -1 : 0) : index;
  return windows[(start + (direction > 0 ? 1 : -1) + windows.length) % windows.length];
}

function switcherStep(index, count, direction, columns, vertical) {
  if (count < 1)
    return -1;
  if (index < 0)
    return direction > 0 ? 0 : count - 1;
  if (!vertical)
    return (index + direction + count) % count;
  const columnCount = Math.max(1, columns);
  const rowCount = Math.ceil(count / columnCount);
  const row = Math.floor(index / columnCount);
  const column = index % columnCount;
  const nextRow = (row + direction + rowCount) % rowCount;
  return Math.min(nextRow * columnCount + column, count - 1);
}

function switcherCloseSelection(index, count) {
  return count < 2 ? -1 : (index + 1) % count;
}

function reconcileSwitcherEntries(entries, selected, openWindows) {
  const remaining = entries.filter(entry => entry.window && openWindows.has(entry.window));
  if (remaining.length === entries.length)
    return {entries, selected};
  const selectedEntry = entries[selected];
  const selectedIndex = remaining.indexOf(selectedEntry);
  return {
    entries: remaining,
    selected: selectedIndex >= 0
      ? selectedIndex
      : (remaining.length ? Math.min(Math.max(selected, 0), remaining.length - 1) : -1)
  };
}

function busctlMessage(line) {
  try {
    const message = typeof line === "string" ? JSON.parse(line) : line;
    return message && typeof message === "object"
      && (Array.isArray(message.body) || ["launcher", "gone", "notify", "notify-result", "notify-closed"].includes(message.type))
      ? message : null;
  } catch (error) {
    return null;
  }
}

function busctlValue(value) {
  let current = value;
  while (current && typeof current === "object" && !Array.isArray(current)) {
    if (Object.prototype.hasOwnProperty.call(current, "data"))
      current = current.data;
    else if (Object.prototype.hasOwnProperty.call(current, "value"))
      current = current.value;
    else
      break;
  }
  return current;
}

function updateLauncherEntries(records, line, maxRecords = 256) {
  const message = busctlMessage(line);
  if (!message)
    return records;
  const next = new Map(records);

  if (message.type === "gone" && typeof message.sender === "string") {
    for (const [key, record] of next) {
      if (record.sender === message.sender)
        next.delete(key);
    }
    return next.size === records.size ? records : next;
  }

  if (message.type === "launcher") {
    const appId = normalizeLauncherAppId(message.appId);
    const sender = typeof message.sender === "string" ? message.sender : "";
    if (!appId || !sender)
      return records;
    const key = `${sender}\u0000${appId}`;
    const previous = next.get(key) || {sender, appId};
    const record = {};
    for (const [field, value] of Object.entries(previous))
      record[field] = value;
    if (Number.isInteger(message.count))
      record.count = Math.max(0, Math.min(1_000_000, message.count));
    if (typeof message.countVisible === "boolean")
      record.countVisible = message.countVisible;
    if (typeof message.urgent === "boolean")
      record.urgent = message.urgent;
    next.delete(key);
    next.set(key, record);
    while (next.size > Math.max(1, maxRecords))
      next.delete(next.keys().next().value);
    return next;
  }

  if (!Array.isArray(message.body))
    return records;
  const body = message.body.map(busctlValue);

  if (message.interface === "org.freedesktop.DBus" && message.member === "NameOwnerChanged"
      && body.length >= 3 && body[2] === "") {
    const owner = body[1];
    for (const [key, record] of next) {
      if (record.sender === owner)
        next.delete(key);
    }
    return next.size === records.size ? records : next;
  }

  if (message.type !== "signal" || message.interface !== "com.canonical.Unity.LauncherEntry"
      || message.member !== "Update" || body.length < 2)
    return records;

  const uri = body[0];
  if (typeof uri !== "string" || !uri.startsWith("application://"))
    return records;
  const appId = normalizeId(uri.slice("application://".length));
  const sender = typeof message.sender === "string" ? message.sender : "";
  const updates = body[1];
  if (!appId || !sender || !updates || typeof updates !== "object" || Array.isArray(updates))
    return records;

  const key = `${sender}\u0000${appId}`;
  const previous = next.get(key) || {sender, appId};
  const record = {};
  for (const [field, value] of Object.entries(previous))
    record[field] = value;
  for (const [field, property] of [["count", "count"], ["count-visible", "countVisible"], ["urgent", "urgent"]]) {
    if (!Object.prototype.hasOwnProperty.call(updates, field))
      continue;
    const value = busctlValue(updates[field]);
    if (field === "count" && Number.isInteger(value))
      record[property] = Math.max(0, Math.min(1_000_000, value));
    else if (field !== "count" && typeof value === "boolean")
      record[property] = value;
  }
  next.delete(key);
  next.set(key, record);
  while (next.size > Math.max(1, maxRecords))
    next.delete(next.keys().next().value);
  return next;
}

function launcherBadge(records, appId) {
  const ids = new Set((Array.isArray(appId) ? appId : [appId]).map(normalizeLauncherAppId).filter(Boolean));
  let hasCount = false;
  let count = 0;
  let urgent = false;
  for (const record of records.values()) {
    if (!ids.has(normalizeLauncherAppId(record.appId)))
      continue;
    if (Number.isInteger(record.count) && record.countVisible === true) {
      hasCount = true;
      count = Math.min(1_000_000, count + record.count);
    }
    if (record.urgent === true)
      urgent = true;
  }
  return {hasCount, count, urgent};
}

function parseNotificationEvent(line) {
  const message = busctlMessage(line);
  if (!message)
    return null;
  if (message.type === "notify") {
    return {
      type: "notify",
      token: String(message.serial || ""),
      serial: message.serial,
      replacesId: Number.isInteger(message.replacesId) ? message.replacesId : 0,
      appName: typeof message.appName === "string" ? message.appName : "",
      desktopEntry: typeof message.desktopEntry === "string" ? message.desktopEntry : ""
    };
  }
  if (message.type === "notify-result" && Number.isInteger(message.serial)
      && Number.isInteger(message.notificationId)) {
    return {type: "notify-result", token: String(message.serial), notificationId: message.notificationId};
  }
  if (message.type === "notify-closed" && Number.isInteger(message.notificationId))
    return {type: "closed", notificationId: message.notificationId};
  if (!Array.isArray(message.body))
    return null;
  const body = message.body.map(busctlValue);

  if (message.type === "method_call" && message.interface === "org.freedesktop.Notifications"
      && message.member === "Notify" && body.length >= 7) {
    const hints = busctlValue(body[6]);
    const desktopEntry = hints && typeof hints === "object" && !Array.isArray(hints)
      ? busctlValue(hints["desktop-entry"]) : "";
    return {
      type: "notify",
      token: `${message.sender || ""}:${message.cookie || ""}`,
      sender: message.sender || "",
      cookie: message.cookie,
      replacesId: Number.isInteger(body[1]) ? body[1] : 0,
      appName: typeof body[0] === "string" ? body[0] : "",
      desktopEntry: typeof desktopEntry === "string" ? desktopEntry : ""
    };
  }

  if (message.type === "method_return" && Number.isInteger(message.reply_cookie)
      && body.length > 0 && Number.isInteger(body[0])) {
    return {
      type: "notify-reply",
      token: `${message.destination || ""}:${message.reply_cookie}`,
      notificationId: body[0]
    };
  }

  if (message.type === "signal" && message.interface === "org.freedesktop.Notifications"
      && message.member === "NotificationClosed" && Number.isInteger(body[0])) {
    return {type: "closed", notificationId: body[0]};
  }

  return null;
}

function notificationAppId(desktopEntry, appName, entries) {
  const desktopId = normalizeId(desktopEntry);
  if (desktopId) {
    const match = entries.find(entry => typeof entry.id === "string"
      && entry.id.trim().toLowerCase() === desktopId);
    if (match)
      return match.id;
  }
  const name = typeof appName === "string" ? appName.trim().toLowerCase() : "";
  if (!name)
    return "";
  return entries.find(entry => typeof entry.name === "string"
    && entry.name.trim().toLowerCase() === name)?.id || "";
}

function notificationCounts(notifications) {
  const counts = new Map();
  for (const appId of notifications.values())
    counts.set(appId, (counts.get(appId) || 0) + 1);
  return counts;
}

function clearNotificationApp(notifications, appId) {
  const id = typeof appId === "string" ? appId.trim().toLowerCase() : "";
  const next = new Map(notifications);
  for (const [notificationId, entryId] of next) {
    if (typeof entryId === "string" && entryId.trim().toLowerCase() === id)
      next.delete(notificationId);
  }
  return next.size === notifications.size ? notifications : next;
}

function keyedWindows(windows) {
  return windows.map(window => ({ key: window, window }));
}

function clientMap(clients) {
  const result = new Map();
  for (const client of clients) {
    if (client && client.wayland)
      result.set(client.wayland, client);
  }
  return result;
}

function updateUrgentAddresses(addresses, address, urgent) {
  const key = String(address || "").replace(/^0x/i, "").toLowerCase();
  if (!/^[0-9a-f]{1,16}$/.test(key))
    return addresses;
  const next = new Set(addresses);
  if (urgent)
    next.add(key);
  else
    next.delete(key);
  return next;
}

function isUrgent(addresses, address) {
  const key = String(address || "").replace(/^0x/i, "").toLowerCase();
  return /^[0-9a-f]{1,16}$/.test(key) && addresses.has(key);
}

function allWindowsParked(windows, isParked) {
  return windows.length > 0 && windows.every(isParked);
}

function restoreAllCommand(addresses) {
  const selectors = Array.from(new Set(addresses.map(windowSelector).filter(Boolean)));
  if (!selectors.length)
    return "";
  const selectorsLua = "{" + selectors.map(selector => JSON.stringify(selector)).join(", ") + "}";

  return `function()
    local monitor = hl.get_active_monitor()
    local workspace = monitor and monitor.active_workspace
    if not workspace then return end
    for _, selector in ipairs(${selectorsLua}) do
      local window = hl.get_window(selector)
      if window and window.workspace and window.workspace.name == "special:minimized" then
        local restoreInternal, restoreClient, restoreTag
        for _, tag in ipairs(window.tags or {}) do
          local internal, client = tag:match("^prychal%-fullscreen%-([1-3])%-([0-3])%*?$")
          if internal then
            restoreInternal, restoreClient = tonumber(internal), tonumber(client)
            restoreTag = "prychal-fullscreen-" .. internal .. "-" .. client
            break
          end
        end
        local moved = hl.dispatch(hl.dsp.window.move({
          workspace = workspace, follow = false, window = selector }))
        if moved and moved.ok == false then return moved end
        if restoreTag then
          if window.fullscreen ~= restoreInternal or window.fullscreen_client ~= restoreClient then
            local restored = hl.dispatch(hl.dsp.window.fullscreen_state({
              internal = restoreInternal, client = restoreClient, action = "set", window = selector }))
            if restored and restored.ok == false then return restored end
          end
          hl.dispatch(hl.dsp.window.tag({ tag = "-" .. restoreTag, window = selector }))
        end
      end
    end
  end`.replace(/\n\s*/g, " ");
}

function edgeRect(side, width, height, length, thickness, inset) {
  if (side === "left" || side === "right") {
    return {x: side === "left" ? inset : width - thickness - inset,
            y: Math.round((height - length) / 2), width: thickness, height: length};
  }
  return {x: Math.round((width - length) / 2),
          y: side === "top" ? inset : height - thickness - inset, width: length, height: thickness};
}

function magnifiedScale(distance, amount, neighbors) {
  const strength = neighbors / 100;
  const factors = [0.5, 0.5 * strength, 0.125 * strength];
  return 1 + (factors[Math.abs(distance)] || 0) * amount / 100;
}

function reservedDockThickness(iconSize, magnification, edgeClearance, launchLift, baseThickness) {
  const scale = magnifiedScale(0, magnification, 0);
  return Math.max(baseThickness, Math.ceil(edgeClearance + iconSize * scale + launchLift + 2));
}

function dockBaseThickness(iconSize, borderPadding, indicatorGap, indicatorStyle, innerPadding = 0, hoverPadding = 0) {
  return iconSize + borderPadding * 2 + dockIndicatorClearance(indicatorStyle, indicatorGap)
    + innerPadding + hoverPadding + 2;
}

function dockIndicatorClearance(indicatorStyle, indicatorGap) {
  return indicatorStyle === "hidden" ? 0 : 7 + indicatorGap;
}

function indicatorThickness(indicatorStyle, active) {
  if (indicatorStyle === "hidden")
    return 0;
  if (indicatorStyle === "line")
    return 2;
  if (indicatorStyle === "pill")
    return 4;
  return active ? 7 : 5;
}

function dockLength(screenLength, appCount, slotSize, endPadding, borderPadding, separatorWidth = 0, separatorCount = 0) {
  separatorWidth = separatorWidth || 8;
  return Math.min(Math.max(84, screenLength - 24),
    Math.max(106, appCount * slotSize + borderPadding * 2 + separatorCount * separatorWidth + 18));
}

function appLabel(app) {
  return app.name || (app.entry && app.entry.name) || app.key;
}

function appPickerCellHeight(fontSize) {
  const size = Number.isFinite(fontSize) ? Math.max(1, fontSize) : 12;
  return Math.max(99, Math.ceil(54 + size * 3.4));
}

function appIconDisplaySize(size) {
  return Math.max(1, Math.round(size * 0.85));
}

function windowCountLabel(count) {
  return count < 2 ? "" : count > 99 ? "99+" : String(count);
}

function launchCommand(entry, helper) {
  return entry && entry.id ? ["python3", helper, entry.id + ".desktop"] : [];
}

function matchingApps(apps, pins, query) {
  const search = String(query || "").trim().toLowerCase();
  const fields = app => {
    const keywords = app.keywords && typeof app.keywords.join === "function"
      ? app.keywords.join(" ") : app.keywords;
    return [
    app.name,
    app.id,
    app.genericName,
    keywords,
    app.comment
    ].map(value => String(value || "").toLowerCase());
  };
  const rank = app => fields(app).some(value => value.startsWith(search)) ? 0 : 1;

  return apps.filter(app => app && !app.noDisplay && !pins.includes(app.id)
    && (search === "" || fields(app).some(value => value.includes(search))))
    .sort((a, b) => rank(a) - rank(b) || String(a.name).localeCompare(String(b.name)));
}

function groupApps(pins, windows, byId, byAppId) {
  const grouped = new Map();
  for (const id of pins) {
    const entry = byId(id);
    if (entry && !grouped.has(normalizeId(entry.id)))
      grouped.set(normalizeId(entry.id), { key: normalizeId(entry.id), entry, pinned: true, windows: [] });
  }

  for (const window of windows) {
    if (!window || !window.appId || window.parent)
      continue;
    const entry = byAppId(window.appId);
    const id = normalizeId(entry ? entry.id : window.appId);
    if (!id)
      continue;
    if (!grouped.has(id))
      grouped.set(id, { key: id, entry, pinned: false, windows: [] });
    grouped.get(id).windows.push(window);
  }

  return Array.from(grouped.values());
}

function orderedApps(apps, order) {
  const byKey = new Map(apps.map(app => [app.key, app]));
  const ordered = new Set(order);
  return order.map(key => byKey.get(key)).filter(app => app)
    .concat(apps.filter(app => !ordered.has(app.key)));
}

function partitionByPinned(apps) {
  const pinned = [];
  const running = [];
  for (const app of apps || [])
    (app && app.pinned ? pinned : running).push(app);
  return pinned.concat(running);
}

function moveApp(order, source, target) {
  const index = order.indexOf(source);
  if (index < 0 || target < 0 || target >= order.length || index === target)
    return order;
  const next = order.slice();
  next.splice(index, 1);
  next.splice(target, 0, source);
  return next;
}

function insertKeys(order, keys, before) {
  const result = order.filter(key => !keys.includes(key));
  const index = result.indexOf(before);
  const insertion = index === -1 ? result.length : index;
  for (let offset = 0; offset < keys.length; offset++)
    result.splice(insertion + offset, 0, keys[offset]);
  return result;
}

function overlaps(left, right) {
  return left.x < right.x + right.width && left.x + left.width > right.x
    && left.y < right.y + right.height && left.y + left.height > right.y;
}

function localDropPaths(urls) {
  return Array.from(new Set(Array.from(urls, url => {
    const text = String(url);
    if (!text.startsWith("file:///"))
      return "";
    try {
      const path = decodeURIComponent(text.slice(7));
      return /[\x00-\x1f\x7f]/.test(path) ? "" : path;
    } catch (error) {
      return "";
    }
  }).filter(Boolean)));
}

function desktopDropPaths(paths) {
  return paths.filter(path => path.endsWith(".desktop"));
}

function visibleClients(clients, workspaces, monitorId) {
  return clients.filter(client => {
    const data = client.lastIpcObject;
    if (!data || data.mapped === false || data.hidden || (client.wayland && client.wayland.minimized))
      return false;
    const output = client.monitor?.id ?? data.monitor ?? client.workspace?.monitor?.id;
    const workspace = client.workspace ? client.workspace.id : data.workspace && data.workspace.id;
    return output != null && Number(output) === monitorId
      && (data.pinned === true || (workspace != null && workspaces.includes(Number(workspace))));
  });
}

function dockObstructed(clients, dock) {
  return clients.some(client => {
    const data = client.lastIpcObject;
    if (!data.at || !data.size)
      return false;
    const x = data.at[0], y = data.at[1], width = data.size[0], height = data.size[1];
    return [x, y, width, height].every(Number.isFinite) && width > 0 && height > 0
      && overlaps(dock, {x, y, width, height});
  });
}

function deferSwitcherBindingSync(root, callLater) {
  if (!root.switcherBindingSyncPending)
    return false;
  root.switcherBindingSyncPending = false;
  callLater(() => root.synchronizeSwitcherBindings());
  return true;
}

function startSwitcherBindingProcess(root, process, competingProcess, command) {
  if (process.running || competingProcess.running) {
    root.switcherBindingSyncPending = true;
    return false;
  }
  root.switcherBindingOutput = "";
  process.exec(command);
  return true;
}

function deferSwitcherBindingResolution(root, staleBindingsFound, callLater) {
  callLater(() => {
    if (root.committedPreferences.switcherEnabled)
      root.applySwitcherBindings();
    else if (staleBindingsFound)
      root.reloadHyprlandBindings();
  });
}

if (typeof module !== "undefined") {
  module.exports = {
    allWindowsParked,
    appIconDisplaySize,
    appMatchesLauncherId,
    busctlMessage,
    clientMap,
    clearNotificationApp,
    dockBaseThickness,
    dockIndicatorClearance,
    dockLength,
    edgeRect,
    isUrgent,
    indicatorThickness,
    keyedWindows,
    matchingApps,
    nextWindow,
    launcherMatchIds,
    launcherBadge,
    notificationAppId,
    notificationCounts,
    parseNotificationEvent,
    restoreAllCommand,
    reservedDockThickness,
    settings,
    reconcileSwitcherEntries,
    switcherEntries,
    switcherCloseSelection,
    switcherStep,
    partitionByPinned,
    deferSwitcherBindingSync,
    startSwitcherBindingProcess,
    deferSwitcherBindingResolution,
    lowerFloatingSiblingsLua,
    windowClickCommand,
    timings,
    normalizeLauncherAppId,
    updateUrgentAddresses,
    updateLauncherEntries
  };
}
