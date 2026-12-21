' Generic hidden launcher: run-hidden.vbs <script-name> [args...]
' Uses SW_HIDE (0) so no console window / taskbar icon appears.
Set ws = CreateObject("WScript.Shell")
dir = Left(WScript.ScriptFullName, InStrRev(WScript.ScriptFullName, "\"))
ps = ws.ExpandEnvironmentStrings("%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe")
If WScript.Arguments.Count < 1 Then WScript.Quit 1
scriptName = WScript.Arguments(0)
rest = ""
For i = 1 To WScript.Arguments.Count - 1
  rest = rest & " " & WScript.Arguments(i)
Next
cmd = """" & ps & """ -NoProfile -STA -ExecutionPolicy Bypass -File """ & dir & scriptName & """" & rest
ws.Run cmd, 0, False
