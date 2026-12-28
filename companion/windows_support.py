"""Windows filesystem and subprocess helpers for the foreground companion."""
import contextlib
import ctypes
from ctypes import wintypes
import os
import subprocess
import sys


def use_current_user_as_owner():
    """Use the current user SID for new files, including in elevated sessions."""
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    security = ctypes.WinDLL("advapi32", use_last_error=True)
    kernel.GetCurrentProcess.restype = wintypes.HANDLE
    kernel.CloseHandle.argtypes = (wintypes.HANDLE,)
    security.OpenProcessToken.argtypes = (wintypes.HANDLE, wintypes.DWORD, ctypes.POINTER(wintypes.HANDLE))
    security.GetTokenInformation.argtypes = (wintypes.HANDLE, ctypes.c_int, wintypes.LPVOID, wintypes.DWORD,
                                            ctypes.POINTER(wintypes.DWORD))
    security.SetTokenInformation.argtypes = (wintypes.HANDLE, ctypes.c_int, wintypes.LPVOID, wintypes.DWORD)
    token = wintypes.HANDLE()
    # TOKEN_QUERY | TOKEN_ADJUST_DEFAULT
    if not security.OpenProcessToken(kernel.GetCurrentProcess(), 0x88, ctypes.byref(token)):
        raise ctypes.WinError(ctypes.get_last_error())
    try:
        length = wintypes.DWORD()
        token_user, token_owner = 1, 4
        security.GetTokenInformation(token, token_user, None, 0, ctypes.byref(length))
        if not length.value:
            raise ctypes.WinError(ctypes.get_last_error())
        buffer = ctypes.create_string_buffer(length.value)
        if not security.GetTokenInformation(token, token_user, buffer, length, ctypes.byref(length)):
            raise ctypes.WinError(ctypes.get_last_error())
        # TOKEN_USER and TOKEN_OWNER both start with a SID pointer.
        owner = ctypes.cast(buffer, ctypes.POINTER(ctypes.c_void_p)).contents
        if not security.SetTokenInformation(token, token_owner, ctypes.byref(owner), ctypes.sizeof(owner)):
            raise ctypes.WinError(ctypes.get_last_error())
    finally:
        kernel.CloseHandle(token)



def ensure_private_directory(path):
    """Create with a protected user-only DACL or verify the existing directory and files."""
    script = r"""
$ErrorActionPreference = 'Stop'
$path = $env:METERKAT_PRIVATE_PATH
$sid = [Security.Principal.WindowsIdentity]::GetCurrent().User
if (![IO.Directory]::Exists($path)) {
    $acl = [Security.AccessControl.DirectorySecurity]::new()
    $acl.SetSecurityDescriptorSddlForm("O:${sid}D:P(A;OICI;FA;;;${sid})")
    [IO.Directory]::CreateDirectory($path, $acl) | Out-Null
}
function Test-Private($item) {
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Reparse point' }
    $acl = $item.GetAccessControl()
    if ($acl.GetOwner([Security.Principal.SecurityIdentifier]) -ne $sid) { throw 'Unexpected owner' }
    $rules = @($acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]))
    if ($rules.Count -ne 1 -or $rules[0].IdentityReference -ne $sid -or
        $rules[0].AccessControlType -ne 'Allow' -or $rules[0].FileSystemRights -ne 'FullControl') {
        throw 'Expected a user-only DACL'
    }
    if ($item.PSIsContainer -and (!$acl.AreAccessRulesProtected -or
        $rules[0].InheritanceFlags -ne 3 -or
        $rules[0].PropagationFlags -ne 'None')) { throw 'Expected protected inheritable permissions' }
}
$directory = Get-Item -LiteralPath $path -Force
if (!$directory.PSIsContainer) { throw 'Expected a directory' }
Test-Private $directory
Get-ChildItem -LiteralPath $path -Force | ForEach-Object { Test-Private $_ }
"""
    powershell = os.path.join(os.environ.get("SystemRoot", r"C:\Windows"),
                              "System32", "WindowsPowerShell", "v1.0", "powershell.exe")
    try:
        subprocess.run([powershell, "-NoProfile", "-NonInteractive", "-Command", script],
                       env=dict(os.environ, METERKAT_PRIVATE_PATH=path),
                       stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
                       timeout=20, check=True)
        for entry in os.scandir(path):
            if entry.is_file(follow_symlinks=False) and os.stat(entry.path, follow_symlinks=False).st_nlink != 1:
                raise OSError("private directory contains a hard-linked file")
    except subprocess.CalledProcessError as exc:
        detail = exc.stderr.decode("utf-8", "replace").strip().splitlines()
        reason = detail[0] if detail else "Windows permissions check failed"
        raise OSError("Could not verify user-only access to %s (%s)" % (path, reason)) from exc
    except (OSError, subprocess.SubprocessError) as exc:
        raise OSError("Could not verify user-only access to %s (%s)" % (path, exc)) from exc


class _BasicJobLimits(ctypes.Structure):
    _fields_ = [
        ("PerProcessUserTimeLimit", ctypes.c_int64), ("PerJobUserTimeLimit", ctypes.c_int64),
        ("LimitFlags", wintypes.DWORD), ("MinimumWorkingSetSize", ctypes.c_size_t),
        ("MaximumWorkingSetSize", ctypes.c_size_t), ("ActiveProcessLimit", wintypes.DWORD),
        ("Affinity", ctypes.c_size_t), ("PriorityClass", wintypes.DWORD),
        ("SchedulingClass", wintypes.DWORD),
    ]


class _ExtendedJobLimits(ctypes.Structure):
    _fields_ = [
        ("BasicLimitInformation", _BasicJobLimits), ("IoInfo", ctypes.c_uint64 * 6),
        ("ProcessMemoryLimit", ctypes.c_size_t), ("JobMemoryLimit", ctypes.c_size_t),
        ("PeakProcessMemoryUsed", ctypes.c_size_t), ("PeakJobMemoryUsed", ctypes.c_size_t),
    ]


@contextlib.contextmanager
def job_process(command, **kwargs):
    """Put a waiting launcher in a kill-on-close job before it starts the provider."""
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)

    def bind(name, result, *parameters):
        function = getattr(kernel, name)
        function.restype = result
        function.argtypes = parameters
        return function

    create = bind("CreateJobObjectW", wintypes.HANDLE, wintypes.LPVOID, wintypes.LPCWSTR)
    close = bind("CloseHandle", wintypes.BOOL, wintypes.HANDLE)
    set_info = bind("SetInformationJobObject", wintypes.BOOL, wintypes.HANDLE, ctypes.c_int,
                    wintypes.LPVOID, wintypes.DWORD)
    open_process = bind("OpenProcess", wintypes.HANDLE, wintypes.DWORD, wintypes.BOOL, wintypes.DWORD)
    assign = bind("AssignProcessToJobObject", wintypes.BOOL, wintypes.HANDLE, wintypes.HANDLE)
    job = create(None, None)
    if not job:
        raise ctypes.WinError(ctypes.get_last_error())
    try:
        limits = _ExtendedJobLimits()
        limits.BasicLimitInformation.LimitFlags = 0x2000  # JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
        if not set_info(job, 9, ctypes.byref(limits), ctypes.sizeof(limits)):
            raise ctypes.WinError(ctypes.get_last_error())
        launcher = ("import subprocess, sys\n"
                    "if sys.stdin.buffer.read(1) == b'1':\n"
                    "    sys.exit(subprocess.call(sys.argv[1:], stdin=subprocess.DEVNULL))\n")
        proc = subprocess.Popen([sys.executable, "-I", "-c", launcher, *command],
                                stdin=subprocess.PIPE, **kwargs)
        try:
            # AssignProcessToJobObject requires PROCESS_SET_QUOTA and PROCESS_TERMINATE.
            handle = open_process(0x101, False, proc.pid)
            if not handle:
                raise ctypes.WinError(ctypes.get_last_error())
            try:
                if not assign(job, handle):
                    raise ctypes.WinError(ctypes.get_last_error())
            finally:
                close(handle)
            proc.stdin.write(b"1")
        finally:
            proc.stdin.close()
        yield proc
    finally:
        close(job)
