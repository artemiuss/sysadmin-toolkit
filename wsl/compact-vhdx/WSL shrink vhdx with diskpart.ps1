param([string]$Distro = 'Ubuntu', [switch]$WhatIf)
& (Join-Path $PSScriptRoot 'Compact-WslDisk.ps1') -Distro $Distro -Method DiskPart -WhatIf:$WhatIf
