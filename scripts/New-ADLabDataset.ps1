<#
.NOTES
===========================================================================
Created on:     2026-12-01
Last Modified:  2026-12-01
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

    [int]$Seed = 42
)

$ErrorActionPreference = 'Stop'
$marker = "SingularVector AD lab dataset v2; seed=$Seed"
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

$units = @(
    @{ Name = 'SVLab';       Path = $domain.DistinguishedName }
    @{ Name = 'People';      Path = $rootDn }
    @{ Name = 'Employees';   Path = $peopleDn }
    @{ Name = 'Contractors'; Path = $peopleDn }
    @{ Name = 'Groups';      Path = $rootDn }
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
        throw "An unrelated OU already exists at '$($existing.DistinguishedName)'."
    }
}

# Generate the same names and titles for the same seed. Stable account IDs
# keep the reporting and group scenarios independent of display names.
$random = [System.Random]::new($Seed)
$givenNames = [System.Collections.Generic.List[string]]::new()
$givenNames.AddRange([string[]]@(
    'Ada', 'Amir', 'Anya', 'Arun', 'Clara', 'Dara', 'Diego', 'Eli',
    'Eva', 'Farah', 'Hana', 'Ian', 'Iris', 'Jules', 'Kai', 'Lea',
    'Lina', 'Mara', 'Mina', 'Nia', 'Nora', 'Omar', 'Ren', 'Rosa',
    'Sam', 'Tara', 'Theo', 'Zara'
))
$surnames = @('Ash', 'Brooks', 'Flint', 'Hart', 'Lake', 'Reed', 'Rowan', 'Vale')
$departments = @(
    @{ Code = 'eng'; Name = 'Engineering'; Titles = @('Systems Engineer', 'Platform Engineer', 'QA Engineer') }
    @{ Code = 'ops'; Name = 'Operations';  Titles = @('Service Analyst', 'Operations Analyst', 'Support Engineer') }
    @{ Code = 'fin'; Name = 'Finance';     Titles = @('Accountant', 'Financial Analyst', 'Payroll Analyst') }
)

$people = @(
    foreach ($department in $departments)
    {
        $head = "svlab-$($department.Code)-head"
        $lead = "svlab-$($department.Code)-lead"

        [pscustomobject]@{ Account = $head; Department = $department.Name; Title = "Head of $($department.Name)"; Manager = $null; Path = $employeesDn }
        [pscustomobject]@{ Account = $lead; Department = $department.Name; Title = "$($department.Name) Team Lead"; Manager = $head; Path = $employeesDn }
        foreach ($number in 1..6)
        {
            [pscustomobject]@{
                Account    = 'svlab-{0}-{1:00}' -f $department.Code, $number
                Department = $department.Name
                Title      = $department.Titles[$random.Next($department.Titles.Count)]
                Manager    = $lead
                Path       = $employeesDn
            }
        }
    }

    [pscustomobject]@{ Account = 'svlab-ops-ext'; Department = 'Operations'; Title = 'Support Contractor'; Manager = 'svlab-ops-lead'; Path = $contractorsDn }
)

$users = @{}

foreach ($person in $people)
{
    $account = $person.Account
    $nameIndex = $random.Next($givenNames.Count)
    $givenName = $givenNames[$nameIndex]
    $givenNames.RemoveAt($nameIndex)
    $surname = $surnames[$random.Next($surnames.Count)]
    $displayName = "$givenName $surname"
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
            Name              = $displayName
            DisplayName       = $displayName
            GivenName         = $givenName
            Surname           = $surname
            Department        = $person.Department
            Title             = $person.Title
            SamAccountName    = $account
            UserPrincipalName = "$account@$LabDomain"
            Path              = $person.Path
            Description       = $marker
            Enabled           = $false
            PassThru          = $true
            Server            = $Server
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
$engineeringStaff = @(1..6 | ForEach-Object { 'svlab-eng-{0:00}' -f $_ })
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
    Users               = $people
    FileReadersDirect   = @('SVLab-Engineering', 'svlab-eng-lead')
    FileReadersExpanded = @('svlab-eng-lead') + $engineeringStaff
}
