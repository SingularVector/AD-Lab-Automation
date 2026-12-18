# Verify the seed in a lab domain

Start with the [README setup](../README.md#seed-a-lab). Use a writable controller in a disposable AD DS domain. Import the ActiveDirectory module and run the commands from the repository root. Run each profile against a fresh lab or a pre-seeding snapshot. The seeder checks the recorded configuration when it reuses the lab OU.

## Default profile

Run the README's seed command with its default settings (`Layout = 'Simple'`). Check the accounts and nested group directly:

```powershell
Get-ADUser -Server $lab.Server -SearchBase $expected.RootOU -Filter * |
    Group-Object Enabled

Get-ADGroupMember -Server $lab.Server -Identity 'SVLab-FileReaders' -Recursive |
    Measure-Object
```

The Windows AD lab returned 25 disabled accounts and seven recursive members.

## Extended profile

On a clean lab, start with a fresh copy of the README's `$lab` hashtable and apply these settings:

```powershell
$lab.UserCount = 501
$lab.ContractorCount = 20
$lab.ServiceAccountCount = 15
$lab.UsersWithoutManager = 10
$lab.ExtendedScenarios = $true

$expected = .\scripts\New-ADLabDataset.ps1 @lab
```

Read the current directory separately from the seeder's expected manifest:

```powershell
$query = @{
    Server     = $lab.Server
    SearchBase = $expected.RootOU
    Filter     = '*'
    Properties = 'DisplayName', 'Manager', 'Department', 'Title'
}
$users = Get-ADUser @query

[pscustomobject]@{
    Total                = @($users).Count
    Disabled             = @($users | Where-Object { -not $_.Enabled }).Count
    Contractors          = @($users | Where-Object SamAccountName -like 'svlab-ops-ext*').Count
    ServiceAccounts      = @($users | Where-Object SamAccountName -like 'svlab-svc-*').Count
    WithoutManager       = @($users | Where-Object { -not $_.Manager }).Count
    FileReadersRecursive = @(Get-ADGroupMember -Server $lab.Server -Identity 'SVLab-FileReaders' -Recursive).Count
    EmptyGroupMembers    = @(Get-ADGroupMember -Server $lab.Server -Identity 'SVLab-Empty').Count
}
```

| Check | Observed in the Windows AD lab |
| --- | ---: |
| Total | 516 |
| Disabled | 516 |
| Contractors | 20 |
| Service accounts | 15 |
| Without a manager | 28 |
| FileReaders recursive members | 160 |
| Empty group members | 0 |

The 28 accounts without managers comprise ten staff members, three department heads and 15 service accounts.

```powershell
$users |
    Where-Object SamAccountName -in 'svlab-eng-01', 'svlab-ops-01', 'svlab-fin-01' |
    Format-Table SamAccountName, Name, DisplayName, Department, Title -AutoSize
```

Engineering 01 and Operations 01 should share a display name and have distinct object names. Operations 01 should have an empty department, and Finance 01 should have an empty title. The exact generated names depend on the seed and PowerShell runtime.

Run the same seed command again and repeat the queries. The live lab returned matching counts on the rerun. A matching readback shows that these observed values stayed consistent. To check repair behavior separately, remove a known fixture group membership in the disposable lab and verify that a rerun restores it.

## Geographic layout with extended scenarios

Start from a clean lab or restore the pre-seeding snapshot. This example uses
the `mcse.lab` profile. Substitute your writable controller and domain if needed.

```powershell
Import-Module ActiveDirectory

$lab = @{
    Server              = 'dc01.mcse.lab'
    LabDomain           = 'mcse.lab'
    Layout              = 'Geographic'
    UserCount           = 250
    ContractorCount     = 30
    ServiceAccountCount = 20
    ExtendedScenarios   = $true
    Seed                = 42
}

$expected = .\scripts\New-ADLabDataset.ps1 @lab
$expected | Select-Object Layout, RootOU
```

`RootOU` should be `OU=SVLab,DC=mcse,DC=lab`. The four regions live under
`SVLab/Sites` and contain eight cities. The seed controls repeatable generation,
including city assignment, when you rerun with the same parameters and PowerShell
runtime. The returned manifest describes what the seeder intended to create.
Query the same domain controller to verify the live directory.

```powershell
$users = @(Get-ADUser -Server $lab.Server -SearchBase $expected.RootOU -Filter * `
    -Properties Office, Manager, DisplayName, Department, Title)
$services = @($users | Where-Object SamAccountName -like 'svlab-svc-*')

[pscustomobject]@{
    Total           = $users.Count
    Disabled        = @($users | Where-Object { -not $_.Enabled }).Count
    Employees       = @($users | Where-Object DistinguishedName -like '*,OU=Employees,*').Count
    Contractors     = @($users | Where-Object DistinguishedName -like '*,OU=Contractors,*').Count
    ServiceAccounts = $services.Count
    ServicesInRoot  = @($services | Where-Object {
        $_.DistinguishedName -like "*,OU=Service Accounts,$($expected.RootOU)" -and -not $_.Office
    }).Count
}

foreach ($site in $expected.Sites) {
    $cityUsers = @(Get-ADUser -Server $lab.Server -SearchBase $site.Employees -Filter * -Properties Office)
    $cityUsers += @(Get-ADUser -Server $lab.Server -SearchBase $site.Contractors -Filter * -Properties Office)
    $groupName = "SVLab-$($site.Code)-Users"
    $group = Get-ADGroup -Server $lab.Server -SearchBase $site.Groups -Filter "SamAccountName -eq '$groupName'"
    $members = @(Get-ADGroupMember -Server $lab.Server -Identity $group.DistinguishedName)

    [pscustomobject]@{
        City              = $site.City
        Users             = $cityUsers.Count
        OfficeMismatches  = @($cityUsers | Where-Object { $_.Office -ne $site.City }).Count
        MembershipMatches = -not (Compare-Object -ReferenceObject @($cityUsers.SamAccountName) `
            -DifferenceObject @($members.SamAccountName))
    }
}
```

Expect 270 disabled accounts in total, including 220 employees, 30 contractors
and 20 service accounts. All 20 services should be in the root Service Accounts
OU with no office. Each of the eight cities should report zero office mismatches
and a matching city group membership. New York's group is `SVLab-NewYork-Users`.

Check the cross-city reporting line, the nested group and the extended fixtures:

```powershell
$engineering01 = $users | Where-Object SamAccountName -eq 'svlab-eng-01'
$engineeringLead = $users | Where-Object SamAccountName -eq 'svlab-eng-lead'
$operations01 = $users | Where-Object SamAccountName -eq 'svlab-ops-01'
$finance01 = $users | Where-Object SamAccountName -eq 'svlab-fin-01'
$direct = @(Get-ADGroupMember -Server $lab.Server -Identity 'SVLab-FileReaders')
$recursive = @(Get-ADGroupMember -Server $lab.Server -Identity 'SVLab-FileReaders' -Recursive)
$operations = @(Get-ADGroupMember -Server $lab.Server -Identity 'SVLab-Operations')

[pscustomobject]@{
    CrossCityManager = ($engineering01.Office -eq 'London' -and $engineeringLead.Office -eq 'Zurich' -and
        $engineering01.Manager -eq $engineeringLead.DistinguishedName)
    DuplicateDisplayName = ($engineering01.DisplayName -eq $operations01.DisplayName -and
        $engineering01.Name -ne $operations01.Name -and $operations01.Office -eq 'London')
    MissingDepartment   = -not $operations01.Department
    MissingTitle        = -not $finance01.Title
    OperationsExclusion = $operations.SamAccountName -notcontains 'svlab-ops-01'
    EmptyGroupMembers   = @(Get-ADGroupMember -Server $lab.Server -Identity 'SVLab-Empty').Count
    FileReadersDirectMatch = -not (Compare-Object -ReferenceObject $expected.FileReadersDirect `
        -DifferenceObject @($direct.SamAccountName))
    FileReadersExpandedMatch = -not (Compare-Object -ReferenceObject $expected.FileReadersExpanded `
        -DifferenceObject @($recursive.SamAccountName))
}
$direct | Select-Object SamAccountName, DistinguishedName
```

Expect every Boolean to be true and the empty group count to be zero. The direct
FileReaders members are the London Engineering group and the Zurich Engineering
lead. FileReaders itself lives in Zurich's Groups OU.

Rerun the seed command with the same `$lab` and repeat the live queries.
