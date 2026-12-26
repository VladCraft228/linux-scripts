#!/usr/bin/env python3
"""Passively monitor launcher badges and desktop notification calls."""

import json
import os
import sys


UNITY_NAME = "com.canonical.Unity"
UNITY_INTERFACE = "com.canonical.Unity.LauncherEntry"
NOTIFICATIONS_INTERFACE = "org.freedesktop.Notifications"
DBUS_INTERFACE = "org.freedesktop.DBus"
DBUS_MONITORING_INTERFACE = "org.freedesktop.DBus.Monitoring"
MAX_RECORDS = 256


def normalize_app_id(value):
    if not isinstance(value, str):
        return ""
    app_id = value.strip()
    if app_id.startswith("application://"):
        app_id = app_id[len("application://"):]
    if app_id.endswith(".desktop"):
        app_id = app_id[:-len(".desktop")]
    return app_id.lower()


def busctl_fallback():
    print(
        "Prychal Dock: PyGObject Gio is unavailable; falling back to busctl "
        "monitor (LauncherEntry may require com.canonical.Unity ownership).",
        file=sys.stderr,
        flush=True,
    )
    command = [
        "busctl", "--user", "monitor", "--json=short",
        "--match", "type='signal',interface='com.canonical.Unity.LauncherEntry',member='Update'",
        "--match", "type='signal',sender='org.freedesktop.DBus',interface='org.freedesktop.DBus',member='NameOwnerChanged'",
        "--match", "type='method_call',interface='org.freedesktop.Notifications',member='Notify'",
        "--match", "type='method_return'",
        "--match", "type='signal',interface='org.freedesktop.Notifications',member='NotificationClosed'",
    ]
    os.execvp(command[0], command)


def unwrap(value, glib):
    if isinstance(value, glib.Variant):
        value = value.unpack()
    if isinstance(value, dict):
        return {key: unwrap(item, glib) for key, item in value.items()}
    if isinstance(value, (tuple, list)):
        return [unwrap(item, glib) for item in value]
    return value


def emit(event):
    print(json.dumps(event, separators=(",", ":"), ensure_ascii=False), flush=True)


def monitor():
    import gi

    gi.require_version("Gio", "2.0")
    from gi.repository import Gio, GLib

    owner_connection = Gio.bus_get_sync(Gio.BusType.SESSION, None)
    dbus_reply = owner_connection.call_sync(
        DBUS_INTERFACE,
        "/org/freedesktop/DBus",
        DBUS_INTERFACE,
        "RequestName",
        GLib.Variant("(su)", (UNITY_NAME, int(Gio.BusNameOwnerFlags.DO_NOT_QUEUE))),
        GLib.VariantType.new("(u)"),
        Gio.DBusCallFlags.NONE,
        -1,
        None,
    )
    name_result = dbus_reply.unpack()[0]
    if name_result not in (1, 4):
        print(
            "Prychal Dock: com.canonical.Unity is already owned; "
            "continuing without replacing or queuing for its owner.",
            file=sys.stderr,
            flush=True,
        )

    records = {}

    def handle_launcher_update(sender, parameters):
        body = unwrap(parameters.unpack(), GLib)
        if len(body) < 2:
            return
        app_id = normalize_app_id(body[0])
        sender = sender or ""
        values = body[1] if isinstance(body[1], dict) else {}
        if not app_id or not sender:
            return
        key = (sender, app_id)
        record = records.get(key, {
            "count": 0,
            "countVisible": False,
            "urgent": False,
        })
        count = values.get("count")
        if isinstance(count, int) and not isinstance(count, bool):
            record["count"] = max(0, min(1_000_000, count))
        for name in ("count-visible", "urgent"):
            value = values.get(name)
            if isinstance(value, bool):
                record["countVisible" if name == "count-visible" else name] = value
        records[key] = record
        if len(records) > MAX_RECORDS:
            records.pop(next(iter(records)))
        emit({
            "type": "launcher",
            "sender": sender,
            "appId": app_id,
            "count": record["count"],
            "countVisible": record["countVisible"],
            "urgent": record["urgent"],
        })

    def handle_name_owner_changed(parameters):
        body = unwrap(parameters.unpack(), GLib)
        if len(body) < 3:
            return
        _name, old_owner, new_owner = body[:3]
        if old_owner and not new_owner:
            for key in [key for key in records if key[0] == old_owner]:
                del records[key]
            emit({"type": "gone", "sender": old_owner})

    owner_connection.signal_subscribe(
        None,
        UNITY_INTERFACE,
        "Update",
        None,
        None,
        Gio.DBusSignalFlags.NONE,
        lambda _conn, sender, _path, _interface, _member, parameters, _data:
            handle_launcher_update(sender, parameters),
        None,
    )
    owner_connection.signal_subscribe(
        DBUS_INTERFACE,
        DBUS_INTERFACE,
        "NameOwnerChanged",
        "/org/freedesktop/DBus",
        None,
        Gio.DBusSignalFlags.NONE,
        lambda _conn, _sender, _path, _interface, _member, parameters, _data:
            handle_name_owner_changed(parameters),
        None,
    )

    rules = [
        "type='method_call',interface='org.freedesktop.Notifications',member='Notify'",
        "type='method_return'",
        "type='signal',interface='org.freedesktop.Notifications',member='NotificationClosed'",
    ]
    address = Gio.dbus_address_get_for_bus_sync(Gio.BusType.SESSION, None)
    monitor_connection = Gio.DBusConnection.new_for_address_sync(
        address,
        Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT
        | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION,
        None,
        None,
    )
    monitor_connection.call_sync(
        DBUS_INTERFACE,
        "/org/freedesktop/DBus",
        DBUS_MONITORING_INTERFACE,
        "BecomeMonitor",
        GLib.Variant("(asu)", (rules, 0)),
        None,
        Gio.DBusCallFlags.NONE,
        -1,
        None,
    )

    pending_notifications = {}

    def handle_message(message):
        body_variant = message.get_body()
        body = unwrap(body_variant.unpack(), GLib) if body_variant is not None else []
        interface = message.get_interface()
        member = message.get_member()

        if (message.get_message_type() == Gio.DBusMessageType.METHOD_CALL
                and interface == NOTIFICATIONS_INTERFACE and member == "Notify"
                and len(body) >= 7):
            app_name = body[0] if isinstance(body[0], str) else ""
            replaces_id = body[1] if isinstance(body[1], int) else 0
            hints = body[6] if isinstance(body[6], dict) else {}
            desktop_entry = hints.get("desktop-entry", "")
            if not isinstance(desktop_entry, str):
                desktop_entry = ""
            serial = message.get_serial()
            pending_notifications[serial] = replaces_id
            if len(pending_notifications) > 512:
                pending_notifications.pop(next(iter(pending_notifications)))
            emit({
                "type": "notify",
                "appName": app_name,
                "desktopEntry": desktop_entry,
                "serial": serial,
                "replacesId": replaces_id,
            })
            return

        if message.get_message_type() == Gio.DBusMessageType.METHOD_RETURN:
            serial = message.get_reply_serial()
            if serial in pending_notifications and body:
                pending_notifications.pop(serial)
                notification_id = body[0]
                if isinstance(notification_id, int):
                    emit({
                        "type": "notify-result",
                        "serial": serial,
                        "notificationId": notification_id,
                    })
            return

        if (message.get_message_type() == Gio.DBusMessageType.SIGNAL
                and interface == NOTIFICATIONS_INTERFACE and member == "NotificationClosed"
                and body and isinstance(body[0], int)):
            emit({"type": "notify-closed", "notificationId": body[0]})

    def filter_message(_connection, message, incoming, _user_data):
        if incoming:
            try:
                handle_message(message)
            except Exception as error:
                print("Prychal Dock badge monitor: " + str(error), file=sys.stderr, flush=True)
        return message

    monitor_connection.add_filter(filter_message, None)
    try:
        GLib.MainLoop().run()
    except Exception as error:
        emit({"type": "monitor-error", "error": str(error)})


def main():
    try:
        import gi  # noqa: F401
    except ImportError:
        busctl_fallback()
    monitor()


if __name__ == "__main__":
    main()
