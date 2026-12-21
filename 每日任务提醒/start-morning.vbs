Set ws = CreateObject("WScript.Shell")
dir = Left(WScript.ScriptFullName, InStrRev(WScript.ScriptFullName, "\"))
ps = ws.ExpandEnvironmentStrings("%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe")
arg = ""
If WScript.Arguments.Count > 0 Then arg = " " & WScript.Arguments(0)
cmd = """" & ps & """ -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File """ & dir & "src\desktop-reminder.ps1""" & arg
ws.Run cmd, 0, False
