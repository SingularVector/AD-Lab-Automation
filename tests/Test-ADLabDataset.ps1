<#
.NOTES
===========================================================================
Created on:     2026-12-14
Last Modified:  2026-12-14
Created by:     SingularVector
Filename:       Test-ADLabDataset.ps1
===========================================================================
#>

# Run in a disposable PowerShell process. No actual AD commands are used.
$ErrorActionPreference = 'Stop'
if (Get-Module ActiveDirectory)
{
    throw 'Start a fresh PowerShell process without ActiveDirectory loaded.'
}

$modulePath = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
$moduleDirectory = Join-Path $modulePath 'ActiveDirectory'
$null = New-Item -ItemType Directory -Path $moduleDirectory
$oldModulePath = $env:PSModulePath

try
{
    $mock = @'
$script:objects = @{}
$script:writes = 0
function Reset-Mock { $script:objects = @{}; $script:writes = 0 }
function Get-MockWrites { $script:writes }
function Get-ADDomain { param($Server) [pscustomobject]@{ DNSRoot = 'adlab.test'; DistinguishedName = 'DC=adlab,DC=test' } }
function Find-Mock {
    param($Filter, $SearchBase)
    $key = ($Filter -split "'")[1]
    $script:objects["$SearchBase|$key"]
}
function Get-ADOrganizationalUnit { param($Filter,$SearchBase,$SearchScope,$Properties,$Server) Find-Mock $Filter $SearchBase }
function Get-ADUser { param($Filter,$SearchBase,$SearchScope,$Properties,$Server) Find-Mock $Filter $SearchBase }
function Get-ADGroup { param($Filter,$SearchBase,$SearchScope,$Properties,$Server) Find-Mock $Filter $SearchBase }
function New-ADOrganizationalUnit {
    param($Name,$Path,$Description,$Server)
    $script:objects["$Path|$Name"] = [pscustomobject]@{ DistinguishedName = "OU=$Name,$Path"; Description = $Description }
    $script:writes++
}
function New-ADUser {
    param($Name,$DisplayName,$GivenName,$Surname,$Department,$Title,$SamAccountName,$UserPrincipalName,$Path,$Description,$Enabled,$PassThru,$Server)
    if ($Enabled) { throw 'Unexpected enabled account' }
    if ($script:objects.ContainsKey("$Path|$SamAccountName")) { throw 'Duplicate user' }
    $user = [pscustomobject]@{ DistinguishedName = "CN=$Name,$Path"; SamAccountName = $SamAccountName; Description = $Description; Manager = $null; GivenName = $GivenName; Department = $Department; Title = $Title }
    $script:objects["$Path|$SamAccountName"] = $user
    $script:writes++
    $user
}
function New-ADGroup {
    param($Name,$SamAccountName,$GroupScope,$GroupCategory,$Path,$Description,$PassThru,$Server)
    $group = [pscustomobject]@{ DistinguishedName = "CN=$Name,$Path"; Description = $Description; Member = @() }
    $script:objects["$Path|$SamAccountName"] = $group
    $script:writes++
    $group
}
function Get-MockObject { param($Identity) $script:objects.Values | Where-Object DistinguishedName -eq $Identity }
function Set-ADUser {
    param($Identity,$Manager,$Server)
    (Get-MockObject $Identity).Manager = $Manager
    $script:writes++
}
function Add-ADGroupMember {
    param($Identity,$Members,$Server)
    $group = Get-MockObject $Identity
    $group.Member += $Members
    $script:writes++
}
'@
    Set-Content -LiteralPath (Join-Path $moduleDirectory 'ActiveDirectory.psm1') -Value $mock
    $env:PSModulePath = $modulePath + [IO.Path]::PathSeparator + $oldModulePath
    Import-Module (Join-Path $moduleDirectory 'ActiveDirectory.psm1') -ErrorAction Stop

    function Assert-True
    {
        param([bool]$Condition, [string]$Message)
        if (-not $Condition)
        {
            throw $Message
        }
    }

    $scriptPath = Join-Path $PSScriptRoot '../scripts/New-ADLabDataset.ps1'
    $lab = @{ Server = 'mock'; LabDomain = 'adlab.test'; Seed = 42 }
    $default = & $scriptPath @lab
    Assert-True ($default.Users.Count -eq 25) 'Default count'
    Assert-True ($default.FileReadersExpanded.Count -eq 7) 'Default nested group count'
    $writes = Get-MockWrites
    $repeat = & $scriptPath @lab
    Assert-True ((Get-MockWrites) -eq $writes) 'Default rerun must not write'
    Assert-True (($default | ConvertTo-Json -Depth 8 -Compress) -eq ($repeat | ConvertTo-Json -Depth 8 -Compress)) 'Default manifest must repeat'

    $rejected = $false
    try { & $scriptPath @lab -UserCount 100 | Out-Null }
    catch { $rejected = $true }
    Assert-True ($rejected -and ((Get-MockWrites) -eq $writes)) 'Different size must fail before writes'

    Reset-Mock
    $large = & $scriptPath @lab -UserCount 501 -ContractorCount 20 -ServiceAccountCount 15 -UsersWithoutManager 10
    Assert-True ($large.Users.Count -eq 516) 'Large dataset count'
    Assert-True (@($large.Users | Where-Object AccountType -eq 'Contractor').Count -eq 20) 'Contractor count'
    Assert-True (@($large.Users | Where-Object AccountType -eq 'Service').Count -eq 15) 'Service count'
    Assert-True ($large.AccountsWithoutManager.Count -eq 28) 'Missing manager count'
    Assert-True (@($large.Users.Account | Sort-Object -Unique).Count -eq 516) 'Account IDs must be unique'
    Assert-True ($large.FileReadersExpanded.Count -eq 160) 'Dynamic engineering group count'
    $writes = Get-MockWrites
    $repeat = & $scriptPath @lab -UserCount 501 -ContractorCount 20 -ServiceAccountCount 15 -UsersWithoutManager 10
    Assert-True ((Get-MockWrites) -eq $writes) 'Large rerun must not write'
    Assert-True (($large | ConvertTo-Json -Depth 8 -Compress) -eq ($repeat | ConvertTo-Json -Depth 8 -Compress)) 'Large manifest must repeat'

    Reset-Mock
    $small = & $scriptPath @lab -UserCount 9 -ContractorCount 0 -ServiceAccountCount 0 -UsersWithoutManager 3
    Assert-True ($small.Users.Count -eq 9 -and $small.AccountsWithoutManager.Count -eq 6) 'Minimum dataset and zero optional counts'

    Reset-Mock
    $rejected = $false
    try { & $scriptPath @lab -UserCount 9 -ContractorCount 1 | Out-Null }
    catch { $rejected = $true }
    Assert-True ($rejected -and ((Get-MockWrites) -eq 0)) 'Invalid counts must fail before writes'
    Write-Host 'Mock AD smoke tests passed.'
}
finally
{
    Remove-Module ActiveDirectory -ErrorAction SilentlyContinue
    $env:PSModulePath = $oldModulePath
    Remove-Item -LiteralPath $modulePath -Recurse -Force
}
