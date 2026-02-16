Set objShell = CreateObject("WScript.Shell")
' Get the path of the current script to find the PS1 file in the same folder
strPath = CreateObject("Scripting.FileSystemObject").GetParentFolderName(WScript.ScriptFullName)
strPSFile = strPath & "\thermal_guardian.ps1"

' Run PowerShell script hidden
' -ExecutionPolicy Bypass allows running if the system has restricted policies
' -WindowStyle Hidden hides the initial PS window
objShell.Run "powershell.exe -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & strPSFile & """", 0, False
