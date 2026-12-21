Set ws = CreateObject("WScript.Shell")
dir = Left(WScript.ScriptFullName, InStrRev(WScript.ScriptFullName, "\"))
ps = ws.ExpandEnvironmentStrings("%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe")
cmd = """" & ps & """ -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File """ & dir & "src\html-server.ps1"" -Port 8765"
ws.Run cmd, 0, False
WScript.Sleep 1500
ws.Run "http://127.0.0.1:8765/#/reminder", 1, False
