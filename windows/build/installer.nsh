; Lets phones reach Thumbdesk through Windows Firewall, but only from Tailscale and the local
; network. Without a rule, Windows asks the first time, and then lets in anyone who can reach it.
!macro removeFirewallRule
  nsExec::Exec '"$SYSDIR\netsh.exe" advfirewall firewall delete rule name="Thumbdesk"'
  Pop $0
!macroend

!macro customInstall
  !insertmacro removeFirewallRule
  nsExec::Exec '"$SYSDIR\netsh.exe" advfirewall firewall add rule name="Thumbdesk" dir=in action=allow program="$INSTDIR\${APP_EXECUTABLE_FILENAME}" remoteip=100.64.0.0/10,fd7a:115c:a1e0::/48,localsubnet enable=yes'
  Pop $0
  ${if} $0 != 0
    DetailPrint "The firewall rule could not be added."
  ${endIf}
!macroend

!macro customUnInstall
  !insertmacro removeFirewallRule
  ; Also "Start with Windows", unless this is only making room for a newer version.
  ${ifNot} ${isUpdated}
    DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "app.thumbdesk.windows"
  ${endIf}
!macroend
