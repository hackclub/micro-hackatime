import ctypes
import subprocess
import threading
from ctypes import wintypes

POINTER = ctypes.c_void_p
PSEUDO_CONSOLE = 0x20016
EXTENDED_STARTUP = 0x80000
UNICODE_ENVIRONMENT = 0x400
USE_HANDLES = 0x100
STILL_RUNNING = 0x102

kernel = ctypes.WinDLL("kernel32", use_last_error=True)


class StartupInfo(ctypes.Structure):
    _fields_ = [
        ("size", wintypes.DWORD),
        ("reserved", wintypes.LPWSTR),
        ("desktop", wintypes.LPWSTR),
        ("title", wintypes.LPWSTR),
        *[(name, wintypes.DWORD) for name in ("x", "y", "width", "height", "columns", "rows", "fill", "flags")],
        ("show", wintypes.WORD),
        ("reserved_size", wintypes.WORD),
        ("reserved_data", POINTER),
        ("input", wintypes.HANDLE),
        ("output", wintypes.HANDLE),
        ("error", wintypes.HANDLE),
        ("attributes", POINTER),
    ]


class ProcessInfo(ctypes.Structure):
    _fields_ = [
        ("process", wintypes.HANDLE),
        ("thread", wintypes.HANDLE),
        ("process_id", wintypes.DWORD),
        ("thread_id", wintypes.DWORD),
    ]


HANDLES = ctypes.POINTER(wintypes.HANDLE)
COUNT = ctypes.POINTER(wintypes.DWORD)
SIZE = ctypes.POINTER(ctypes.c_size_t)

SIGNATURES = {
    "CreatePipe": [HANDLES, HANDLES, POINTER, wintypes.DWORD],
    "CreatePseudoConsole": [wintypes.DWORD, wintypes.HANDLE, wintypes.HANDLE, wintypes.DWORD, ctypes.POINTER(POINTER)],
    "ClosePseudoConsole": [POINTER],
    "InitializeProcThreadAttributeList": [POINTER, wintypes.DWORD, wintypes.DWORD, SIZE],
    "UpdateProcThreadAttribute": [POINTER, wintypes.DWORD, ctypes.c_size_t, POINTER, ctypes.c_size_t, POINTER, POINTER],
    "CreateProcessW": [
        wintypes.LPCWSTR, wintypes.LPWSTR, POINTER, POINTER, wintypes.BOOL, wintypes.DWORD, POINTER,
        wintypes.LPCWSTR, POINTER, ctypes.POINTER(ProcessInfo),
    ],
    "ReadFile": [wintypes.HANDLE, POINTER, wintypes.DWORD, COUNT, POINTER],
    "WriteFile": [wintypes.HANDLE, POINTER, wintypes.DWORD, COUNT, POINTER],
    "WaitForSingleObject": [wintypes.HANDLE, wintypes.DWORD],
    "TerminateProcess": [wintypes.HANDLE, wintypes.UINT],
    "CloseHandle": [wintypes.HANDLE],
}
for function, types in SIGNATURES.items():
    getattr(kernel, function).argtypes = types
kernel.CreatePseudoConsole.restype = ctypes.c_long
kernel.ClosePseudoConsole.restype = None


def must(worked):
    if not worked:
        raise ctypes.WinError(ctypes.get_last_error())


def pipe():
    reading, writing = wintypes.HANDLE(), wintypes.HANDLE()
    must(kernel.CreatePipe(reading, writing, None, 0))
    return reading, writing


class Process:
    def __init__(self, handle):
        self.handle = handle

    def wait(self, timeout):
        if kernel.WaitForSingleObject(self.handle, int(timeout * 1000)) == STILL_RUNNING:
            raise subprocess.TimeoutExpired("micro", timeout)


class Terminal:
    def __init__(self, argv, env, cwd, cols, rows, on_output):
        self.on_output = on_output
        console_input, self.input = pipe()
        self.output, console_output = pipe()
        self.console = POINTER()
        size = cols | rows << 16
        code = kernel.CreatePseudoConsole(size, console_input, console_output, 0, ctypes.byref(self.console))
        kernel.CloseHandle(console_input)
        kernel.CloseHandle(console_output)
        if code != 0:
            raise ctypes.WinError(code)
        needed = ctypes.c_size_t()
        kernel.InitializeProcThreadAttributeList(None, 1, 0, ctypes.byref(needed))
        attributes = ctypes.create_string_buffer(needed.value)
        must(kernel.InitializeProcThreadAttributeList(attributes, 1, 0, ctypes.byref(needed)))
        must(kernel.UpdateProcThreadAttribute(
            attributes, 0, PSEUDO_CONSOLE, self.console, ctypes.sizeof(POINTER), None, None))
        startup = StartupInfo(size=ctypes.sizeof(StartupInfo), flags=USE_HANDLES)
        startup.attributes = ctypes.cast(attributes, POINTER)
        pairs = sorted(env.items(), key=lambda pair: pair[0].upper())
        block = ctypes.create_unicode_buffer("".join(f"{name}={value}\0" for name, value in pairs) + "\0")
        line = ctypes.create_unicode_buffer(subprocess.list2cmdline(argv))
        flags = EXTENDED_STARTUP | UNICODE_ENVIRONMENT
        info = ProcessInfo()
        must(kernel.CreateProcessW(
            None, line, None, None, False, flags, block, cwd, ctypes.byref(startup), ctypes.byref(info)))
        kernel.CloseHandle(info.thread)
        self.process = Process(info.process)
        self.reader = threading.Thread(target=self.read, daemon=True)
        self.reader.start()

    def read(self):
        data, count = ctypes.create_string_buffer(65536), wintypes.DWORD()
        while kernel.ReadFile(self.output, data, len(data), ctypes.byref(count), None) and count.value:
            self.on_output(data.raw[:count.value])

    def write(self, data):
        count = wintypes.DWORD()
        while data:
            must(kernel.WriteFile(self.input, data, len(data), ctypes.byref(count), None))
            data = data[count.value:]

    def alive(self):
        return kernel.WaitForSingleObject(self.process.handle, 0) == STILL_RUNNING

    def crash(self):
        kernel.TerminateProcess(self.process.handle, 1)

    def kill_all(self):
        self.crash()
        self.close()

    def kill(self):
        if self.alive():
            kernel.TerminateProcess(self.process.handle, 1)
        self.process.wait(10)
        self.close()

    def close(self):
        if self.console is None:
            return
        kernel.ClosePseudoConsole(self.console)
        self.console = None
        self.reader.join(2)
        kernel.CloseHandle(self.input)
        kernel.CloseHandle(self.output)
