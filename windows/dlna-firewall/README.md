# DLNA firewall rules

Review the source subnet and network profile. Use elevated Windows PowerShell to apply.

```powershell
.\Apply-DLNA-Subnet.ps1 -Network 192.168.1.0/24 -Profile Private -WhatIf
```

Remove `-WhatIf` to allow inbound TCP 2869 and 10243 and UDP 1900 for the subnet. The script checks the resulting rules and writes a local status JSON file. `Any` allows these rules across all profiles, including public networks.

To undo, inspect the rules with `Get-NetFirewallRule -Group 'DLNA home subnet'`. To remove this group's rules, run `Get-NetFirewallRule -Group 'DLNA home subnet' | Remove-NetFirewallRule -Confirm`.

## Verification

Preview the target profile and ports before changing firewall rules.

![Private subnet firewall preview](../../docs/images/dlna.png)
