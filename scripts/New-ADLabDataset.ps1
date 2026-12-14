<#
.NOTES
===========================================================================
Created on:     2026-12-01
Last Modified:  2026-12-14
Created by:     Daniele Catanesi
Filename:       New-ADLabDataset.ps1
===========================================================================

.SYNOPSIS
    Seed an existing AD DS lab with a small, repeatable dataset.

.DESCRIPTION
    Creates nested OUs, disabled synthetic users and groups, then adds
    reporting lines and group memberships. Use in a disposable lab domain.
#>

#Requires -Modules ActiveDirectory

[CmdletBinding()]
param
(
    [Parameter(Mandatory)]
    [string]$Server,

    [Parameter(Mandatory)]
    [string]$LabDomain,

    [int]$Seed = 42,

    [ValidateRange(9, 10000)]
    [int]$UserCount = 25,

    [ValidateRange(0, 10000)]
    [int]$ContractorCount = 1,

    [ValidateRange(0, 10000)]
    [int]$ServiceAccountCount = 0,

    [ValidateRange(0, 10000)]
    [int]$UsersWithoutManager = 0
)

$ErrorActionPreference = 'Stop'
# Reserve a head, a lead and at least one staff member per department.
$staffCount = $UserCount - $ContractorCount - 6
if ($staffCount -lt 3)
{
    throw 'UserCount must allow nine employees in addition to ContractorCount.'
}

if ($UsersWithoutManager -gt $staffCount)
{
    throw 'UsersWithoutManager cannot exceed the number of non-management employees.'
}

# Different configurations must use a fresh dataset rather than silently
# mixing marked objects created with different assumptions.
$marker = "SingularVector AD lab dataset v3; seed=$Seed; users=$UserCount; contractors=$ContractorCount; services=$ServiceAccountCount; missingManagers=$UsersWithoutManager"
$domain = Get-ADDomain -Server $Server

if ($domain.DNSRoot -ne $LabDomain)
{
    throw "Server '$Server' returned domain '$($domain.DNSRoot)', expected '$LabDomain'."
}

$rootDn = "OU=SVLab,$($domain.DistinguishedName)"
$peopleDn = "OU=People,$rootDn"
$employeesDn = "OU=Employees,$peopleDn"
$contractorsDn = "OU=Contractors,$peopleDn"
$groupsDn = "OU=Groups,$rootDn"
$servicesDn = "OU=Service Accounts,$rootDn"

$units = @(
    @{ Name = 'SVLab';       Path = $domain.DistinguishedName }
    @{ Name = 'People';      Path = $rootDn }
    @{ Name = 'Employees';   Path = $peopleDn }
    @{ Name = 'Contractors'; Path = $peopleDn }
    @{ Name = 'Groups';      Path = $rootDn }
    if ($ServiceAccountCount -gt 0)
    {
        @{ Name = 'Service Accounts'; Path = $rootDn }
    }
)

foreach ($unit in $units)
{
    $name = $unit.Name
    $lookup = @{
        Filter      = "Name -eq '$name'"
        SearchBase  = $unit.Path
        SearchScope = 'OneLevel'
        Properties  = 'Description'
        Server      = $Server
    }
    $existing = Get-ADOrganizationalUnit @lookup

    if (-not $existing)
    {
        New-ADOrganizationalUnit @unit -Description $marker -Server $Server
    }
    elseif ($existing.Description -ne $marker)
    {
        throw "OU '$($existing.DistinguishedName)' has a different dataset marker. Use a fresh lab or restore the pre-seeding snapshot."
    }
}

# Generate the same names and titles for the same seed. Stable account IDs
# keep the reporting and group scenarios independent of display names.
$random = [System.Random]::new($Seed)
$givenNames = @(
    'Ada', 'Amir', 'Anya', 'Arun', 'Clara', 'Dara', 'Diego', 'Eli',
    'Eva', 'Farah', 'Hana', 'Ian', 'Iris', 'Jules', 'Kai', 'Lea',
    'Lina', 'Mara', 'Mina', 'Nia', 'Nora', 'Omar', 'Ren', 'Rosa',
    'Sam', 'Tara', 'Theo', 'Zara'
)
$surnames = @('Ash', 'Brooks', 'Flint', 'Hart', 'Lake', 'Reed', 'Rowan', 'Vale')
$departments = @(
    @{ Code = 'eng'; Name = 'Engineering'; Titles = @('Systems Engineer', 'Platform Engineer', 'QA Engineer') }
    @{ Code = 'ops'; Name = 'Operations';  Titles = @('Service Analyst', 'Operations Analyst', 'Support Engineer') }
    @{ Code = 'fin'; Name = 'Finance';     Titles = @('Accountant', 'Financial Analyst', 'Payroll Analyst') }
)

# Distribute staff as evenly as possible across the departments.
$baseStaff = [int][Math]::Floor($staffCount / $departments.Count)
$remainder = $staffCount % $departments.Count
$departmentIndex = 0

$people = @(
    foreach ($department in $departments)
    {
        $head = "svlab-$($department.Code)-head"
        $lead = "svlab-$($department.Code)-lead"

        [pscustomobject]@{ Account = $head; Department = $department.Name; Title = "Head of $($department.Name)"; Manager = $null; Path = $employeesDn; AccountType = 'Employee'; Role = 'Head' }
        [pscustomobject]@{ Account = $lead; Department = $department.Name; Title = "$($department.Name) Team Lead"; Manager = $head; Path = $employeesDn; AccountType = 'Employee'; Role = 'Lead' }

        $departmentStaff = $baseStaff
        if ($departmentIndex -lt $remainder)
        {
            $departmentStaff++
        }

        for ($number = 1; $number -le $departmentStaff; $number++)
        {
            [pscustomobject]@{
                Account     = 'svlab-{0}-{1:00}' -f $department.Code, $number
                Department  = $department.Name
                Title       = $department.Titles[$random.Next($department.Titles.Count)]
                Manager     = $lead
                Path        = $employeesDn
                AccountType = 'Employee'
                Role        = 'Staff'
            }
        }

        $departmentIndex++
    }

    for ($number = 1; $number -le $ContractorCount; $number++)
    {
        # Keep the original contractor account ID for the first contractor.
        $account = 'svlab-ops-ext'
        if ($number -gt 1)
        {
            $account = 'svlab-ops-ext-{0:00}' -f $number
        }

        [pscustomobject]@{ Account = $account; Department = 'Operations'; Title = 'Support Contractor'; Manager = 'svlab-ops-lead'; Path = $contractorsDn; AccountType = 'Contractor'; Role = 'Contractor' }
    }

    for ($number = 1; $number -le $ServiceAccountCount; $number++)
    {
        [pscustomobject]@{
            Account     = 'svlab-svc-{0:000}' -f $number
            Department  = $null
            Title       = $null
            Manager     = $null
            Path        = $servicesDn
            AccountType = 'Service'
            Role        = 'Service'
        }
    }
)

# Select exact missing-manager cases deterministically from ordinary staff.
# Department heads and service accounts already have no manager.
$staff = @($people | Where-Object Role -eq 'Staff')
for ($number = 0; $number -lt $UsersWithoutManager; $number++)
{
    $index = $random.Next($number, $staff.Count)
    $selected = $staff[$index]
    $staff[$index] = $staff[$number]
    $staff[$number] = $selected
    $selected.Manager = $null
}

$users = @{}

foreach ($person in $people)
{
    $account = $person.Account
    # Names can repeat in a large directory. The stable account ID is used
    # as the CN so users with identical display names can share an OU.
    $givenName = $null
    $surname = $null
    $displayName = $account
    if ($person.AccountType -ne 'Service')
    {
        $givenName = $givenNames[$random.Next($givenNames.Count)]
        $surname = $surnames[$random.Next($surnames.Count)]
        $displayName = "$givenName $surname"
    }
    $person | Add-Member -NotePropertyName DisplayName -NotePropertyValue $displayName

    $lookup = @{
        Filter      = "SamAccountName -eq '$account'"
        SearchBase  = $person.Path
        SearchScope = 'OneLevel'
        Properties  = 'Manager', 'Description'
        Server      = $Server
    }
    $existing = Get-ADUser @lookup

    if (-not $existing)
    {
        $newUser = @{
            Name              = $account
            DisplayName       = $displayName
            SamAccountName    = $account
            UserPrincipalName = "$account@$LabDomain"
            Path              = $person.Path
            Description       = $marker
            Enabled           = $false
            PassThru          = $true
            Server            = $Server
        }
        if ($person.AccountType -ne 'Service')
        {
            $newUser.GivenName = $givenName
            $newUser.Surname = $surname
            $newUser.Department = $person.Department
            $newUser.Title = $person.Title
        }

        $existing = New-ADUser @newUser
    }
    elseif ($existing.Description -ne $marker)
    {
        throw "An unrelated account already uses '$account' in the lab OU."
    }

    $users[$account] = $existing
}

# All accounts now exist, so each manager can be resolved to its exact DN.
foreach ($person in $people)
{
    if (-not $person.Manager)
    {
        continue
    }

    $user = $users[$person.Account]
    $manager = $users[$person.Manager]

    if ($user.Manager -ne $manager.DistinguishedName)
    {
        Set-ADUser -Identity $user.DistinguishedName -Manager $manager.DistinguishedName -Server $Server
    }
}

$groups = @{}

foreach ($name in 'SVLab-Engineering', 'SVLab-FileReaders')
{
    $lookup = @{
        Filter      = "SamAccountName -eq '$name'"
        SearchBase  = $groupsDn
        SearchScope = 'OneLevel'
        Properties  = 'Member', 'Description'
        Server      = $Server
    }
    $existing = Get-ADGroup @lookup

    if (-not $existing)
    {
        $newGroup = @{
            Name           = $name
            SamAccountName = $name
            GroupScope     = 'Global'
            GroupCategory  = 'Security'
            Path           = $groupsDn
            Description    = $marker
            PassThru       = $true
            Server         = $Server
        }
        $existing = New-ADGroup @newGroup
    }
    elseif ($existing.Description -ne $marker)
    {
        throw "An unrelated group already uses '$name' in the lab OU."
    }

    $groups[$name] = $existing
}

$engineering = $groups['SVLab-Engineering']
$fileReaders = $groups['SVLab-FileReaders']
$engineeringStaff = @($people | Where-Object { $_.Department -eq 'Engineering' -and $_.Role -eq 'Staff' } | Select-Object -ExpandProperty Account)
$memberships = @(
    foreach ($account in $engineeringStaff)
    {
        @{ Group = $engineering; Member = $users[$account] }
    }
    @{ Group = $fileReaders; Member = $engineering }
    @{ Group = $fileReaders; Member = $users['svlab-eng-lead'] }
)

foreach ($membership in $memberships)
{
    $group = $membership.Group
    $memberDn = $membership.Member.DistinguishedName

    if ($group.Member -notcontains $memberDn)
    {
        Add-ADGroupMember -Identity $group.DistinguishedName -Members $memberDn -Server $Server
    }
}

# Return the expected fixture so it can be saved or compared with AD queries.
[pscustomobject]@{
    Domain              = $domain.DNSRoot
    Seed                = $Seed
    RootOU              = $rootDn
    UserCount           = $UserCount
    ContractorCount     = $ContractorCount
    ServiceAccountCount = $ServiceAccountCount
    UsersWithoutManager = $UsersWithoutManager
    AccountsWithoutManager = @($people | Where-Object { -not $_.Manager } | Select-Object -ExpandProperty Account)
    Users               = $people
    FileReadersDirect   = @('SVLab-Engineering', 'svlab-eng-lead')
    FileReadersExpanded = @('svlab-eng-lead') + $engineeringStaff
}
