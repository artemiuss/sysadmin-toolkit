param([string]$Distro = 'Ubuntu', [switch]$WhatIf)
& (Join-Path $PSScriptRoot 'Compact-WslDisk.ps1') -Distro $Distro -Method OptimizeVhd -WhatIf:$WhatIf
