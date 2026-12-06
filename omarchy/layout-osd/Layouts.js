const labels = {
  english: ["EN", "English"],
  ukrainian: ["UK", "Українська"],
  russian: ["RU", "Русский"],
  german: ["DE", "Deutsch"],
  polish: ["PL", "Polski"],
  french: ["FR", "Français"],
  spanish: ["ES", "Español"],
  italian: ["IT", "Italiano"],
  portuguese: ["PT", "Português"],
  turkish: ["TR", "Türkçe"],
  czech: ["CS", "Čeština"],
  japanese: ["JA", "日本語"],
  arabic: ["AR", "العربية"]
};

const UNTYPED_KEYBOARD_RE = /^(hl-virtual-keyboard|virtual-keyboard|power-button|sleep-button|lid-switch|video-bus)|(-wmi-hotkeys|-wireless-radio-control|consumer-control|system-control|avrcp)(-\d+)?$/i;

let layoutBriefs = Object.create(null);
let labelCache = Object.create(null);

function setBriefs(text) {
  const next = Object.create(null);
  let brief = "";

  const lines = String(text || "").split("\n");
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    if (/^\s*- /.test(line))
      brief = "";

    const field = line.match(/^  (brief|description): (.*)$/);
    if (!field)
      continue;

    if (field[1] === "brief") {
      brief = field[2].replace(/^'|'$/g, "");
    } else if (brief) {
      next[field[2]] = brief;
      brief = "";
    }
  }

  layoutBriefs = next;
  labelCache = Object.create(null);
}

function keymapLabel(keymap) {
  if (Object.prototype.hasOwnProperty.call(labelCache, keymap))
    return labelCache[keymap];

  const name = keymap.split(/[ (]/, 1)[0].toLowerCase();
  let resolved;
  if (Object.prototype.hasOwnProperty.call(labels, name)) {
    resolved = labels[name];
  } else if (Object.prototype.hasOwnProperty.call(layoutBriefs, keymap)) {
    const brief = layoutBriefs[keymap].split("-")[0];
    resolved = [brief.slice(0, 3).toUpperCase(), keymap];
  } else {
    resolved = [Array.from(name).slice(0, 3).join("").toUpperCase(), keymap];
  }

  labelCache[keymap] = resolved;
  return resolved;
}

function isKeyboard(name) {
  return typeof name === "string" && name.length > 0 && !UNTYPED_KEYBOARD_RE.test(name);
}

function layoutEvent(eventOrData) {
  let name = "";
  let keymap = "";

  if (typeof eventOrData === "string") {
    const separator = eventOrData.indexOf(",");
    if (separator < 1)
      return null;
    name = eventOrData.slice(0, separator);
    keymap = eventOrData.slice(separator + 1).trim();
  } else if (eventOrData) {
    let parts = null;
    try {
      if (eventOrData.parse)
        parts = eventOrData.parse(2);
    } catch (error) {
      parts = null;
    }

    if (parts && parts.length >= 2) {
      name = String(parts[0] || "");
      keymap = String(parts[1] || "").trim();
    } else if (typeof eventOrData.data === "string") {
      return layoutEvent(eventOrData.data);
    }
  }

  return isKeyboard(name) && keymap && keymap.length <= 160 ? { name, keymap } : null;
}

function applySnapshot(prevLayouts, prevCaps, output, checkLayout) {
  let devices;
  try {
    devices = JSON.parse(output);
  } catch (error) {
    return null;
  }

  if (!devices || !Array.isArray(devices.keyboards))
    return null;

  const list = devices.keyboards;
  const valid = [];

  let mainKeyboard = null;
  let firstKeyboard = null;
  let layoutChanged = null;
  let layoutsDirty = false;
  let layoutMatches = 0;

  let capsChanged = null;
  let capsDirty = false;
  let capsMatches = 0;

  for (let i = 0; i < list.length; i++) {
    const kb = list[i];
    if (!kb || !isKeyboard(kb.name)
      || typeof kb.active_keymap !== "string"
      || kb.active_keymap.length === 0 || kb.active_keymap.length > 160) {
      continue;
    }

    valid.push(kb);
    if (!firstKeyboard)
      firstKeyboard = kb;
    if (kb.main && !mainKeyboard)
      mainKeyboard = kb;

    if (checkLayout) {
      if (prevLayouts.has(kb.name)) {
        layoutMatches += 1;
        if (prevLayouts.get(kb.name) !== kb.active_keymap) {
          layoutsDirty = true;
          if (!layoutChanged || kb.main)
            layoutChanged = kb;
        }
      } else {
        layoutsDirty = true;
      }
    }

    if (typeof kb.capsLock === "boolean") {
      if (prevCaps.has(kb.name)) {
        capsMatches += 1;
        if (prevCaps.get(kb.name) !== kb.capsLock) {
          capsDirty = true;
          if (!capsChanged || kb.main)
            capsChanged = kb;
        }
      } else {
        capsDirty = true;
      }
    }
  }

  let layoutStates = prevLayouts;
  if (checkLayout && (layoutsDirty || layoutMatches !== prevLayouts.size)) {
    layoutStates = new Map();
    for (let i = 0; i < valid.length; i++)
      layoutStates.set(valid[i].name, valid[i].active_keymap);
  }

  let capsStates = prevCaps;
  if (capsDirty || capsMatches !== prevCaps.size) {
    capsStates = new Map();
    for (let i = 0; i < valid.length; i++) {
      if (typeof valid[i].capsLock === "boolean")
        capsStates.set(valid[i].name, valid[i].capsLock);
    }
  }

  return {
    hasKeyboards: valid.length > 0,
    initialKeyboard: mainKeyboard || firstKeyboard,
    layoutStates,
    layoutChanged,
    capsStates,
    capsChanged
  };
}
