/*
 * Nicell Shield launcher  -  nicell.ie
 *
 * Starts the app (app\NicellShield.ps1, next to this file) with Windows PowerShell and no console
 * window. It does nothing else: no network access, no files written, no settings changed.
 *
 *   MODE_APP       "Nicell Shield.exe"            runs as administrator (see the manifest)
 *   MODE_SELFTEST  "Nicell Shield Self-test.exe"  normal rights, runs the read-only self-test
 */
#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#include <windows.h>

#ifndef LOAD_LIBRARY_SEARCH_SYSTEM32
#define LOAD_LIBRARY_SEARCH_SYSTEM32 0x00000800
#endif

#define TITLE L"Nicell Shield"
#define BUF 2048

static void say(const wchar_t *text, UINT icon)
{
    MessageBoxW(NULL, text, TITLE, MB_OK | icon | MB_SETFOREGROUND);
}

/* dst = a + b, always terminated; returns 0 if it did not fit */
static int join2(wchar_t *dst, size_t cap, const wchar_t *a, const wchar_t *b)
{
    size_t la = lstrlenW(a), lb = lstrlenW(b);
    if (la + lb + 1 > cap) { if (cap) dst[0] = 0; return 0; }
    lstrcpyW(dst, a);
    lstrcpyW(dst + la, b);
    return 1;
}

static int exists(const wchar_t *path)
{
    DWORD a = GetFileAttributesW(path);
    return (a != INVALID_FILE_ATTRIBUTES) && !(a & FILE_ATTRIBUTE_DIRECTORY);
}

int WINAPI wWinMain(HINSTANCE inst, HINSTANCE prev, PWSTR args, int show)
{
    static wchar_t dir[BUF], script[BUF], sys[BUF], ps[BUF], cmd[BUF * 4], msg[BUF * 2];
    STARTUPINFOW si;
    PROCESS_INFORMATION pi;
    DWORD n, code = 0, waited;
    wchar_t *slash;
    (void)inst; (void)prev; (void)show; (void)args;

    /* Only ever load libraries from the Windows system folder, never from the folder this program sits in. */
    SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_SYSTEM32);

    n = GetModuleFileNameW(NULL, dir, BUF);
    if (n == 0 || n >= BUF) { say(L"Nicell Shield could not work out where it is installed.", MB_ICONERROR); return 2; }
    slash = NULL;
    for (wchar_t *p = dir; *p; p++) if (*p == L'\\' || *p == L'/') slash = p;
    if (!slash) { say(L"Nicell Shield could not work out where it is installed.", MB_ICONERROR); return 2; }
    *slash = 0;

    if (!join2(script, BUF, dir, L"\\app\\NicellShield.ps1") || !exists(script)) {
        say(L"The \"app\" folder is missing.\n\nKeep this program next to its \"app\" folder, or install Nicell Shield again.", MB_ICONWARNING);
        return 3;
    }

    n = GetSystemDirectoryW(sys, BUF);
    if (n == 0 || n >= BUF || !join2(ps, BUF, sys, L"\\WindowsPowerShell\\v1.0\\powershell.exe") || !exists(ps)) {
        say(L"Windows PowerShell was not found on this PC.\n\nNicell Shield needs Windows 10 or Windows 11.", MB_ICONERROR);
        return 4;
    }

    /* "powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "<dir>\app\NicellShield.ps1" [switches] */
    cmd[0] = 0;
    if (!join2(cmd, BUF * 4, L"\"", ps)) return 5;
    if (!join2(cmd, BUF * 4, cmd, L"\" -NoProfile -ExecutionPolicy Bypass -File \"")) return 5;
    if (!join2(cmd, BUF * 4, cmd, script)) return 5;
    if (!join2(cmd, BUF * 4, cmd, L"\"")) return 5;
#ifdef MODE_SELFTEST
    if (!join2(cmd, BUF * 4, cmd, L" -SelfTest -ShowReport")) return 5;
#else
    if (args && args[0]) {
        if (!join2(cmd, BUF * 4, cmd, L" ")) return 5;
        if (!join2(cmd, BUF * 4, cmd, args)) { say(L"The command line is too long.", MB_ICONERROR); return 5; }
    }
#endif

    ZeroMemory(&si, sizeof si);
    si.cb = sizeof si;
    ZeroMemory(&pi, sizeof pi);
    /* CREATE_NO_WINDOW: PowerShell gets no console at all, so nothing flashes on screen.
       Working directory = the Windows system folder, not the app folder. */
    if (!CreateProcessW(ps, cmd, NULL, NULL, FALSE, CREATE_NO_WINDOW, NULL, sys, &si, &pi)) {
        DWORD e = GetLastError();
        wsprintfW(msg, L"Nicell Shield could not start Windows PowerShell (error %lu).", e);
        say(msg, MB_ICONERROR);
        return 6;
    }

#ifdef MODE_SELFTEST
    /* The self-test takes about half a minute; the report opens in Notepad when it is done. */
    waited = WaitForSingleObject(pi.hProcess, 5 * 60 * 1000);
    if (waited == WAIT_OBJECT_0) GetExitCodeProcess(pi.hProcess, &code);
    else code = 0;
#else
    /* Stay for a few seconds only to catch a start-up failure, then leave the app running. */
    waited = WaitForSingleObject(pi.hProcess, 6000);
    if (waited == WAIT_OBJECT_0) {
        GetExitCodeProcess(pi.hProcess, &code);
        if (code != 0) {
            wsprintfW(msg, L"Nicell Shield closed straight away (code %lu).\n\nRun \"Nicell Shield Self-test\" from the same folder: its report says what is wrong.", code);
            say(msg, MB_ICONWARNING);
        }
    } else {
        code = 0;
    }
#endif
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return (int)code;
}
