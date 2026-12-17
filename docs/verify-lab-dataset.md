# Verify the seed in a lab domain

Start with the [README setup](../README.md#seed-a-lab). Use a writable controller in a disposable AD DS domain. Run each profile against a fresh lab or a pre-seeding snapshot. The seeder checks the recorded configuration when it reuses the lab OU.

## Default profile

Run the README's seed command with its default settings. Check the accounts and nested group directly:

```powershell
Get-ADUser -Server $lab.Server -SearchBase $expected.RootOU -Filter * |
    Group-Object Enabled

Get-ADGroupMember -Server $lab.Server -Identity 'SVLab-FileReaders' -Recursive |
    Measure-Object
```

The Windows AD lab returned 25 disabled accounts and seven recursive members.

## Extended profile

On a clean lab, set the following values on the README's `$lab` hashtable, then seed:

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
