' Generic hidden launcher: wscript run-hidden.vbs <script-name> [args...]
' Uses SW_HIDE (0) so no console window / taskbar icon appears.
' NOTE: keep this file pure ASCII (no BOM). Non-ASCII comments get mis-decoded
' by wscript under GBK code pages and can swallow line breaks.
' Scripts are resolved relative to this file (src\<script-name>).
Option Explicit
Dim ws, fso, baseDir, ps, scriptName, scriptPath, rest, cmd, i
Set ws = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
baseDir = Left(WScript.ScriptFullName, InStrRev(WScript.ScriptFullName, "\"))
ps = ws.ExpandEnvironmentStrings("%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe")
If WScript.Arguments.Count < 1 Then WScript.Quit 1
scriptName = WScript.Arguments(0)
scriptPath = baseDir & scriptName
If Not fso.FileExists(scriptPath) Then scriptPath = fso.GetParentFolderName(baseDir) & "\" & scriptName
rest = ""
For i = 1 To WScript.Arguments.Count - 1
  rest = rest & " " & WScript.Arguments(i)
Next
' -WindowStyle Hidden hides the console without inheriting SW_HIDE into WinForms windows.
cmd = """" & ps & """ -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File """ & scriptPath & """" & rest
ws.Run cmd, 0, False
