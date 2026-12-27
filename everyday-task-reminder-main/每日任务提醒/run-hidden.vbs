' Generic hidden launcher: run-hidden.vbs <script-name> [args...]
' Uses SW_HIDE (0) so no console window / taskbar icon appears.
' 脚本位于 src\ 时自动解析为 src\<script-name>；兼容旧的同目录脚本。
Set ws = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
dir = Left(WScript.ScriptFullName, InStrRev(WScript.ScriptFullName, "\"))
ps = ws.ExpandEnvironmentStrings("%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe")
If WScript.Arguments.Count < 1 Then WScript.Quit 1
scriptName = WScript.Arguments(0)
scriptPath = dir & scriptName
If Not fso.FileExists(scriptPath) Then scriptPath = dir & "src\" & scriptName
rest = ""
For i = 1 To WScript.Arguments.Count - 1
  rest = rest & " " & WScript.Arguments(i)
Next
cmd = """" & ps & """ -NoProfile -STA -ExecutionPolicy Bypass -File """ & scriptPath & """" & rest
ws.Run cmd, 0, False
