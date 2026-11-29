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

function keymapLabel(keymap) {
  const name = keymap.split(/[ (]/, 1)[0].toLowerCase();
  if (Object.prototype.hasOwnProperty.call(labels, name))
    return labels[name];

  return [Array.from(name).slice(0, 3).join("").toUpperCase(), keymap];
}

function isKeyboard(name) {
  return typeof name === "string" && name.length > 0
    && !/(^hl-virtual-keyboard|^virtual-keyboard|^power-button|^sleep-button|^lid-switch|^video-bus|wmi-hotkeys|consumer-control|system-control|avrcp)/i.test(name);
}

function layoutEvent(data) {
  if (typeof data !== "string")
    return null;

  const separator = data.indexOf(",");
  if (separator < 1)
    return null;

  const name = data.slice(0, separator);
  const keymap = data.slice(separator + 1).trim();
  return isKeyboard(name) && keymap && keymap.length <= 160 ? { name, keymap } : null;
}

function keyboardSnapshot(output) {
  let devices;
  try {
    devices = JSON.parse(output);
  } catch (error) {
    return null;
  }

  if (!devices || !Array.isArray(devices.keyboards))
    return null;

  return devices.keyboards.filter(keyboard => keyboard && isKeyboard(keyboard.name)
    && typeof keyboard.active_keymap === "string"
    && keyboard.active_keymap.length > 0 && keyboard.active_keymap.length <= 160);
}

function layoutChange(previous, keyboards) {
  const changed = keyboards.filter(keyboard =>
    previous.has(keyboard.name) && previous.get(keyboard.name) !== keyboard.active_keymap);
  return {
    states: new Map(keyboards.map(keyboard => [keyboard.name, keyboard.active_keymap])),
    changed: changed.find(keyboard => keyboard.main) || changed[0] || null
  };
}

function capsChange(previous, keyboards) {
  const current = keyboards.filter(keyboard => typeof keyboard.capsLock === "boolean");
  const changed = current.filter(keyboard =>
    previous.has(keyboard.name) && previous.get(keyboard.name) !== keyboard.capsLock);
  return {
    states: new Map(current.map(keyboard => [keyboard.name, keyboard.capsLock])),
    changed: changed.find(keyboard => keyboard.main) || changed[0] || null
  };
}
