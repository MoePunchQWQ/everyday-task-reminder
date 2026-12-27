' Hidden launcher: run the first-run permission wizard without a console window.
Set ws = CreateObject("WScript.Shell")
dir = Left(WScript.ScriptFullName, InStrRev(WScript.ScriptFullName, "\"))
ps = ws.ExpandEnvironmentStrings("%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe")
cmd = """" & ps & """ -NoProfile -STA -ExecutionPolicy Bypass -File """ & dir & "src\setup-wizard.ps1"""
ws.Run cmd, 0, False
