<#
.NOTES
===========================================================================
Created on:     2026-12-14
Last Modified:  2026-12-18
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
    param($Name,$DisplayName,$GivenName,$Surname,$Department,$Title,$SamAccountName,$UserPrincipalName,$Path,$Description,$Enabled,$PassThru,$Server,$EmployeeID,$Company,$Office,$EmailAddress,$OtherAttributes)
    if ($Enabled) { throw 'Unexpected enabled account' }
    if ($script:objects.ContainsKey("$Path|$SamAccountName")) { throw 'Duplicate user' }
    $user = [pscustomobject]@{ DistinguishedName = "CN=$Name,$Path"; SamAccountName = $SamAccountName; Name = $Name; Description = $Description; Manager = $null; GivenName = $GivenName; Surname = $Surname; Department = $Department; Title = $Title; EmployeeID = $EmployeeID; Company = $Company; Office = $Office; Mail = $EmailAddress; EmployeeType = $OtherAttributes.employeeType; DisplayName = $DisplayName }
    $script:objects["$Path|$SamAccountName"] = $user
    $script:writes++
    $user
}
function New-ADGroup {
    param($Name,$SamAccountName,$GroupScope,$GroupCategory,$Path,$Description,$PassThru,$Server)
    $group = [pscustomobject]@{ DistinguishedName = "CN=$Name,$Path"; Description = $Description; SamAccountName = $SamAccountName; Member = @() }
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
    $employee = $default.Users | Where-Object Account -eq 'svlab-eng-01'
    $actualEmployee = Get-MockObject "CN=$($employee.Name),$($employee.Path)"
    $expectedDisplayName = "$($actualEmployee.Surname), $($actualEmployee.GivenName)"
    Assert-True ($actualEmployee.DisplayName -ceq $expectedDisplayName) 'AD display name uses surname, given name'
    $firstEmployee = $default.Users[0]
    $actualFirstEmployee = Get-MockObject "CN=$($firstEmployee.Name),$($firstEmployee.Path)"
    Assert-True ($actualFirstEmployee.Name -ceq $actualFirstEmployee.DisplayName) 'First AD object uses the display name as its CN'
    Assert-True ($employee.DisplayName -ceq $expectedDisplayName) 'Manifest uses the same display name'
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
    $uniqueNames = @($large.Users | ForEach-Object { "$($_.Name)|$($_.Path)" } | Sort-Object -Unique)
    Assert-True ($uniqueNames.Count -eq 516) 'Object names must be unique within each OU'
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
    Reset-Mock
    $extended = & $scriptPath @lab -ExtendedScenarios -ServiceAccountCount 2
    Assert-True ($extended.Groups.Count -eq 5) 'Extended group count'
    Assert-True (($extended.Groups | Where-Object Name -eq 'SVLab-Empty').DirectMembers.Count -eq 0) 'Empty group'
    Assert-True (($extended.Groups | Where-Object Name -eq 'SVLab-Operations').DirectMembers.Count -eq 5) 'Ops group excludes first staff member'
    $eng = $extended.Users | Where-Object Account -eq 'svlab-eng-01'
    $ops = $extended.Users | Where-Object Account -eq 'svlab-ops-01'
    $fin = $extended.Users | Where-Object Account -eq 'svlab-fin-01'
    Assert-True ($eng.DisplayName -eq $ops.DisplayName -and $eng.Account -ne $ops.Account) 'Duplicate display names'
    Assert-True ($ops.Name -ceq "$($ops.DisplayName) ($($ops.Account))" -and $ops.Name -ne $eng.Name) 'Duplicate names use an account suffix'
    Assert-True (-not $ops.Department -and -not $fin.Title) 'Known missing attributes'
    $actualOps = Get-MockObject "CN=$($ops.Name),$($ops.Path)"
    Assert-True (-not $actualOps.Department -and $actualOps.EmployeeID -eq $ops.EmployeeID -and $actualOps.EmployeeType -eq 'Employee') 'Extended attributes written'
    $human = @($extended.Users | Where-Object AccountType -ne 'Service')
    Assert-True (@($human.EmployeeID | Sort-Object -Unique).Count -eq 25) 'Unique employee IDs'
    $writes = Get-MockWrites
    $again = & $scriptPath @lab -ExtendedScenarios -ServiceAccountCount 2
    Assert-True ((Get-MockWrites) -eq $writes) 'Extended rerun must not write'
    Assert-True (($extended | ConvertTo-Json -Depth 8 -Compress) -eq ($again | ConvertTo-Json -Depth 8 -Compress)) 'Extended manifest must repeat'
    Reset-Mock
    $geo = & $scriptPath @lab -Layout Geographic -ExtendedScenarios -ServiceAccountCount 2
    Assert-True ($geo.Sites.Count -eq 8) 'Geographic layout has eight cities'
    Assert-True (@($geo.Sites.Region | Sort-Object -Unique).Count -eq 4) 'Geographic layout has four regions'
    foreach ($site in $geo.Sites)
    {
        $group = $geo.Groups | Where-Object Name -eq "SVLab-$($site.Code)-Users"
        Assert-True ($group.Path -eq $site.Groups) 'City group is in its own Groups OU'
        $actual = Get-MockObject "CN=$($group.Name),$($site.Groups)"
        $localUsers = @($geo.Users | Where-Object City -eq $site.City)
        Assert-True ($localUsers.Count -gt 0 -and @($actual.Member).Count -eq $localUsers.Count) 'City group contains its local people'
        foreach ($person in $localUsers)
        {
            Assert-True ($person.Path -in @($site.Employees, $site.Contractors)) 'User is under the correct city'
            $actualUser = Get-MockObject "CN=$($person.Name),$($person.Path)"
            Assert-True ($actualUser.Office -eq $site.City -and $actualUser.DistinguishedName -in $actual.Member) 'Office and city membership match placement'
        }
    }

    $eng = $geo.Users | Where-Object Account -eq 'svlab-eng-01'
    $ops = $geo.Users | Where-Object Account -eq 'svlab-ops-01'
    $lead = $geo.Users | Where-Object Account -eq 'svlab-eng-lead'
    $actualEng = Get-MockObject "CN=$($eng.Name),$($eng.Path)"
    Assert-True ($eng.City -eq 'London' -and $lead.City -eq 'Zurich' -and $actualEng.Manager -eq "CN=$($lead.Name),$($lead.Path)") 'Cross-city manager is linked'
    Assert-True ($eng.Path -eq $ops.Path -and $eng.DisplayName -eq $ops.DisplayName -and $eng.Name -ne $ops.Name) 'Extended duplicate stays in the same OU'
    $readerGroup = $geo.Groups | Where-Object Name -eq 'SVLab-FileReaders'
    $engineeringGroup = $geo.Groups | Where-Object Name -eq 'SVLab-Engineering'
    $actualReaders = Get-MockObject "CN=$($readerGroup.Name),$($readerGroup.Path)"
    Assert-True ($readerGroup.Path -ne $engineeringGroup.Path -and "CN=$($engineeringGroup.Name),$($engineeringGroup.Path)" -in $actualReaders.Member) 'Nested groups cross city OUs'
    Assert-True (@($geo.Users | Where-Object { $_.AccountType -eq 'Service' -and $_.Path -eq "OU=Service Accounts,$($geo.RootOU)" }).Count -eq 2) 'Service accounts remain central'

    $writes = Get-MockWrites
    $again = & $scriptPath @lab -Layout Geographic -ExtendedScenarios -ServiceAccountCount 2
    Assert-True ((Get-MockWrites) -eq $writes) 'Geographic rerun must not write'
    Assert-True (($geo | ConvertTo-Json -Depth 8 -Compress) -eq ($again | ConvertTo-Json -Depth 8 -Compress)) 'Geographic placement must repeat'

    $rejected = $false
    try { & $scriptPath @lab -ExtendedScenarios -ServiceAccountCount 2 | Out-Null }
    catch { $rejected = $_.Exception.Message -like '*different dataset marker*' }
    Assert-True ($rejected -and ((Get-MockWrites) -eq $writes)) 'Switching layouts must fail before writes'
    # Keep the existing fixture and create a separately named one in the same domain.
    $custom = & $scriptPath @lab -Layout Geographic -ExtendedScenarios -ServiceAccountCount 2 -Prefix DemoLab
    Assert-True ($custom.Prefix -ceq 'DemoLab' -and $custom.RootOU -like 'OU=DemoLab,*') 'Custom root and manifest prefix'
    Assert-True (@($custom.Users | Where-Object Account -notlike 'demolab-*').Count -eq 0) 'Every custom account uses the prefix'
    Assert-True (@($custom.Groups | Where-Object Name -notlike 'DemoLab-*').Count -eq 0) 'Every custom group uses the prefix'
    $agent = $custom.Users | Where-Object Account -eq 'demolab-eng-01'
    $duplicate = $custom.Users | Where-Object Account -eq 'demolab-ops-01'
    Assert-True ($agent.Manager -eq 'demolab-eng-lead' -and $agent.City -eq 'London') 'Custom manager and placement'
    Assert-True ($agent.DisplayName -eq $duplicate.DisplayName -and $agent.Path -eq $duplicate.Path -and -not $duplicate.Department) 'Custom duplicate and missing department'
    Assert-True ('DemoLab-Engineering' -cin $custom.FileReadersDirect -and 'demolab-eng-lead' -cin $custom.FileReadersExpanded) 'Custom nested group manifest'
    $writes = Get-MockWrites
    $null = & $scriptPath @lab -Layout Geographic -ExtendedScenarios -ServiceAccountCount 2 -Prefix DemoLab
    Assert-True ((Get-MockWrites) -eq $writes) 'Custom rerun must not write'

    $rejected = $false
    try { & $scriptPath @lab -Prefix 'bad,name' | Out-Null }
    catch { $rejected = $true }
    Assert-True ($rejected -and ((Get-MockWrites) -eq $writes)) 'Invalid prefix must fail before writes'
    Write-Host 'Mock AD smoke tests passed.'
}
finally
{
    Remove-Module ActiveDirectory -ErrorAction SilentlyContinue
    $env:PSModulePath = $oldModulePath
    Remove-Item -LiteralPath $modulePath -Recurse -Force
}
