"""List Windows game controllers or record one controller's local DirectInput transitions."""

import argparse
import ctypes as c
import json
import sys
import time
import uuid
from contextlib import contextmanager
from pathlib import Path


class GUID(c.Structure):
    _fields_ = [("data", c.c_ubyte * 16)]

    @classmethod
    def parse(cls, value):
        return cls.from_buffer_copy(uuid.UUID(value).bytes_le)


class DeviceInstance(c.Structure):
    _fields_ = [
        ("size", c.c_uint32), ("instance", GUID), ("product", GUID), ("kind", c.c_uint32),
        ("name", c.c_wchar * 260), ("product_name", c.c_wchar * 260), ("ff_driver", GUID),
        ("usage_page", c.c_uint16), ("usage", c.c_uint16),
    ]


class ObjectFormat(c.Structure):
    _fields_ = [
        ("guid", c.c_void_p), ("offset", c.c_uint32), ("kind", c.c_uint32), ("flags", c.c_uint32)
    ]


class DataFormat(c.Structure):
    _fields_ = [
        ("size", c.c_uint32), ("object_size", c.c_uint32), ("flags", c.c_uint32),
        ("data_size", c.c_uint32), ("count", c.c_uint32), ("objects", c.POINTER(ObjectFormat)),
    ]


def method(obj, slot, result, *types):
    table = c.cast(obj, c.POINTER(c.POINTER(c.c_void_p))).contents
    return c.WINFUNCTYPE(result, c.c_void_p, *types)(table[slot])


def check(result, operation):
    if result < 0:
        raise RuntimeError(f"{operation} failed (0x{result & 0xffffffff:08X}).")


@contextmanager
def direct_input():
    module = c.WinDLL("kernel32").GetModuleHandleW
    module.argtypes, module.restype = [c.c_wchar_p], c.c_void_p
    create = c.WinDLL("dinput8").DirectInput8Create
    create.argtypes = [c.c_void_p, c.c_uint32, c.POINTER(GUID), c.POINTER(c.c_void_p), c.c_void_p]
    create.restype = c.c_int32
    interface = c.c_void_p()
    iid = GUID.parse("BF798031-483A-4DA2-AA99-5D64ED369700")  # IDirectInput8W
    check(create(module(None), 0x0800, c.byref(iid), c.byref(interface), None), "DirectInput8Create")
    try:
        yield interface
    finally:
        method(interface, 2, c.c_uint32)(interface)


def controllers(interface):
    callback_type = c.WINFUNCTYPE(c.c_int, c.POINTER(DeviceInstance), c.c_void_p)
    found = []

    @callback_type
    def collect(item, _context):
        found.append((item.contents.name, GUID.from_buffer_copy(item.contents.instance)))
        return 1  # DIENUM_CONTINUE

    enumerate_devices = method(interface, 4, c.c_int32, c.c_uint32, callback_type, c.c_void_p, c.c_uint32)
    check(enumerate_devices(interface, 4, collect, None, 1), "Enumerate attached game controllers")
    return found


@contextmanager
def acquire(interface, guid):
    device = c.c_void_p()
    create = method(interface, 3, c.c_int32, c.POINTER(GUID), c.POINTER(c.c_void_p), c.c_void_p)
    check(create(interface, c.byref(guid), c.byref(device), None), "Open controller")
    try:
        # Optional axes and buttons let the same format work with small and large devices.
        objects = (ObjectFormat * 136)()
        for n in range(8):
            objects[n] = ObjectFormat(None, 4 * n, 0x80000002 | (n << 8), 0)
        for n in range(128):
            objects[8 + n] = ObjectFormat(None, 32 + n, 0x80000004 | (n << 8), 0)
        fmt = DataFormat(c.sizeof(DataFormat), c.sizeof(ObjectFormat), 1, 160, len(objects), objects)
        check(method(device, 11, c.c_int32, c.POINTER(DataFormat))(device, c.byref(fmt)), "Set data format")
        desktop = c.WinDLL("user32").GetDesktopWindow
        desktop.restype = c.c_void_p
        check(method(device, 13, c.c_int32, c.c_void_p, c.c_uint32)(device, desktop(), 10),
              "Enable background nonexclusive access")
        check(method(device, 7, c.c_int32)(device), "Acquire")
        try:
            yield device
        finally:
            method(device, 8, c.c_int32)(device)  # Unacquire
    finally:
        method(device, 2, c.c_uint32)(device)


def state(raw):
    axes = [c.c_int32.from_buffer(raw, n * 4).value for n in range(8)]
    buttons = [n + 1 for n in range(128) if raw[32 + n] & 0x80]
    return axes, buttons


def capture(device, seconds, output):
    poll = method(device, 25, c.c_int32)
    read = method(device, 9, c.c_int32, c.c_uint32, c.c_void_p)
    raw = (c.c_ubyte * 160)()
    start = time.monotonic()
    previous = None
    with output.open("x", encoding="utf-8", buffering=1) as log:
        while time.monotonic() - start < seconds:
            poll(device)
            check(read(device, len(raw), raw), "Read controller state")
            axes, buttons = state(raw)
            current = ([value // 128 for value in axes], buttons)
            if current != previous:
                row = {"seconds": round(time.monotonic() - start, 3), "axes": axes, "buttons": buttons}
                log.write(json.dumps(row) + "\n")
                previous = current
            time.sleep(0.02)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    choose = parser.add_mutually_exclusive_group(required=True)
    choose.add_argument("--list", action="store_true", help="show attached game controller names and indices")
    choose.add_argument("--device", help="exact controller name")
    choose.add_argument("--index", type=int, help="index from --list for controllers with duplicate names")
    parser.add_argument("--output", type=Path, help="new JSON-lines file to create")
    parser.add_argument("--seconds", type=float, default=30, help="capture duration (default 30)")
    args = parser.parse_args()
    if sys.platform != "win32":
        parser.error("This tool needs Windows DirectInput.")
    if not args.list and (not args.output or not 0 < args.seconds <= 3600):
        parser.error("Choose a new --output file and a duration from above zero to 3600 seconds.")
    with direct_input() as interface:
        found = controllers(interface)
        if args.list:
            for i, (name, _) in enumerate(found):
                print(f"{i}  {name}")
            return
        matches = [entry for i, entry in enumerate(found) if
                   (i == args.index if args.index is not None else entry[0] == args.device)]
        if len(matches) != 1:
            parser.error("Choose exactly one connected game controller. Use --list to see current indices.")
        name, guid = matches[0]
        with acquire(interface, guid) as device:
            print(f"Reading {name} for {args.seconds:g} seconds. Press Ctrl+C to finish early.", flush=True)
            capture(device, args.seconds, args.output)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        pass
    except (OSError, RuntimeError) as error:
        sys.exit(str(error))
