<#
.NOTES
===========================================================================
Created on:     2026-12-01
Last Modified:  2026-12-18
Created by:     Daniele Catanesi - SingularVector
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
    [int]$UsersWithoutManager = 0,

    [ValidateSet('Simple', 'Geographic')]
    [string]$Layout = 'Simple',

    [switch]$ExtendedScenarios,

    # The longest generated user logon names must fit in 20 characters.
    [ValidatePattern('\A[A-Za-z][A-Za-z0-9]{0,6}\z')]
    [string]$Prefix = 'SVLab'
)

$ErrorActionPreference = 'Stop'
$accountPrefix = $Prefix.ToLowerInvariant()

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

if ($ExtendedScenarios)
{
    $marker += '; extended=true'
}

if ($Layout -eq 'Geographic')
{
    $marker += '; layout=geographic'
}

$domain = Get-ADDomain -Server $Server

if ($domain.DNSRoot -ne $LabDomain)
{
    throw "Server '$Server' returned domain '$($domain.DNSRoot)', expected '$LabDomain'."
}

$rootDn = "OU=$Prefix,$($domain.DistinguishedName)"
$peopleDn = "OU=People,$rootDn"
$employeesDn = "OU=Employees,$peopleDn"
$contractorsDn = "OU=Contractors,$peopleDn"
$groupsDn = "OU=Groups,$rootDn"
$servicesDn = "OU=Service Accounts,$rootDn"

$regions = [ordered]@{
    Europe = @('Zurich', 'London')
    America = @('New York', 'Toronto')
    Asia = @('Singapore', 'Tokyo')
    Oceania = @('Sydney', 'Auckland')
}
$sites = [ordered]@{}

$units = @(
    @{ Name = $Prefix;       Path = $domain.DistinguishedName }
    if ($Layout -eq 'Geographic')
    {
        $sitesDn = "OU=Sites,$rootDn"
        @{ Name = 'Sites'; Path = $rootDn }

        foreach ($region in $regions.Keys)
        {
            $regionDn = "OU=$region,$sitesDn"
            @{ Name = $region; Path = $sitesDn }

            foreach ($city in $regions[$region])
            {
                $cityDn = "OU=$city,$regionDn"
                $cityPeopleDn = "OU=People,$cityDn"
                $sites[$city] = [pscustomobject]@{
                    Region      = $region
                    City        = $city
                    Code        = $city.Replace(' ', '')
                    Employees   = "OU=Employees,$cityPeopleDn"
                    Contractors = "OU=Contractors,$cityPeopleDn"
                    Groups      = "OU=Groups,$cityDn"
                }

                @{ Name = $city;          Path = $regionDn }
                @{ Name = 'People';      Path = $cityDn }
                @{ Name = 'Employees';   Path = $cityPeopleDn }
                @{ Name = 'Contractors'; Path = $cityPeopleDn }
                @{ Name = 'Groups';      Path = $cityDn }
            }
        }
    }
    else
    {
        @{ Name = 'People';      Path = $rootDn }
        @{ Name = 'Employees';   Path = $peopleDn }
        @{ Name = 'Contractors'; Path = $peopleDn }
        @{ Name = 'Groups';      Path = $rootDn }
    }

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
        $head = "$accountPrefix-$($department.Code)-head"
        $lead = "$accountPrefix-$($department.Code)-lead"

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
                Account     = "$accountPrefix-{0}-{1:00}" -f $department.Code, $number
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
        $account = "$accountPrefix-ops-ext"
        if ($number -gt 1)
        {
            $account = "$accountPrefix-ops-ext-{0:00}" -f $number
        }

        [pscustomobject]@{ Account = $account; Department = 'Operations'; Title = 'Support Contractor'; Manager = "$accountPrefix-ops-lead"; Path = $contractorsDn; AccountType = 'Contractor'; Role = 'Contractor' }
    }

    for ($number = 1; $number -le $ServiceAccountCount; $number++)
    {
        [pscustomobject]@{
            Account     = "$accountPrefix-svc-{0:000}" -f $number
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

if ($Layout -eq 'Geographic')
{
    # Shuffle city order once, then cycle through it to spread the population.
    # Keep this random stream separate from names, titles and manager selection.
    $placementRandom = [System.Random]::new($Seed)
    $cityOrder = @($sites.Keys)
    for ($index = $cityOrder.Count - 1; $index -gt 0; $index--)
    {
        $otherIndex = $placementRandom.Next($index + 1)
        $city = $cityOrder[$index]
        $cityOrder[$index] = $cityOrder[$otherIndex]
        $cityOrder[$otherIndex] = $city
    }

    # Anchor the cross-city reporting example and the same-OU duplicate.
    $fixedCities = @{
        ("$accountPrefix-eng-lead") = 'Zurich'
        ("$accountPrefix-eng-01")   = 'London'
    }
    if ($ExtendedScenarios)
    {
        $fixedCities["$accountPrefix-ops-01"] = 'London'
    }

    $nextCity = 0
    foreach ($person in $people)
    {
        if ($person.AccountType -eq 'Service')
        {
            continue
        }

        $city = $fixedCities[$person.Account]
        if (-not $city)
        {
            $city = $cityOrder[$nextCity % $cityOrder.Count]
            $nextCity++
        }
        $site = $sites[$city]

        $person.Path = $site.Employees
        if ($person.AccountType -eq 'Contractor')
        {
            $person.Path = $site.Contractors
        }

        $person | Add-Member -NotePropertyMembers @{
            Region = $site.Region
            City   = $site.City
            Office = $site.City
        }
    }
}

$users = @{}
$usedNamesByPath = @{}
$identityNumber = 0
$duplicateGivenName = $null
$duplicateSurname = $null

foreach ($person in $people)
{
    $account = $person.Account
    $givenName = $null
    $surname = $null
    $displayName = $account
    if ($person.AccountType -ne 'Service')
    {
        $givenName = $givenNames[$random.Next($givenNames.Count)]
        $surname = $surnames[$random.Next($surnames.Count)]
        if ($ExtendedScenarios)
        {
            # Guarantee a duplicate display name without compromising account IDs.
            switch ($account)
            {
                "$accountPrefix-eng-01"
                {
                    $duplicateGivenName = $givenName
                    $duplicateSurname = $surname
                }
                "$accountPrefix-ops-01"
                {
                    $givenName = $duplicateGivenName
                    $surname = $duplicateSurname
                }
            }
        }
        $displayName = "$surname, $givenName"
    }
    # AD requires unique object names within each OU. Keep display names
    # identical and distinguish later duplicates by their stable logon ID.
    if (-not $usedNamesByPath.ContainsKey($person.Path))
    {
        $usedNamesByPath[$person.Path] = @{}
    }

    $namesInOU = $usedNamesByPath[$person.Path]
    $objectName = $displayName
    if ($namesInOU.ContainsKey($objectName))
    {
        $objectName = "$displayName ($account)"
    }

    $namesInOU[$objectName] = $true
    $person | Add-Member -NotePropertyMembers @{
        Name        = $objectName
        DisplayName = $displayName
    }

    if ($ExtendedScenarios -and $person.AccountType -ne 'Service')
    {
        # Assign synthetic HR attributes, with two known incomplete records.
        $identityNumber++
        $person | Add-Member -NotePropertyMembers @{
            EmployeeID   = 'SV-{0:00000}' -f $identityNumber
            EmployeeType = $person.AccountType
            Company      = 'SingularVector Lab'
            Mail         = "$account@example.test"
        }

        if ($Layout -eq 'Simple')
        {
            $office = @('Zurich', 'Locarno', 'Geneva')[($identityNumber - 1) % 3]
            $person | Add-Member -NotePropertyName Office -NotePropertyValue $office
        }

        switch ($account)
        {
            "$accountPrefix-ops-01" { $person.Department = $null }
            "$accountPrefix-fin-01" { $person.Title = $null }
        }
    }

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
            Name              = $objectName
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
            if ($person.Department)
            {
                $newUser.Department = $person.Department
            }
            if ($person.Title)
            {
                $newUser.Title = $person.Title
            }

            if ($person.Office)
            {
                $newUser.Office = $person.Office
            }

            if ($ExtendedScenarios)
            {
                $newUser.EmployeeID = $person.EmployeeID
                $newUser.Company = $person.Company
                $newUser.EmailAddress = $person.Mail
                $newUser.OtherAttributes = @{ 'employeeType' = $person.EmployeeType }
            }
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

$groupNames = @("$Prefix-Engineering", "$Prefix-FileReaders")
if ($ExtendedScenarios)
{
    $groupNames += "$Prefix-Operations", "$Prefix-Finance", "$Prefix-Empty"
}

$groupPaths = @{}
foreach ($name in $groupNames)
{
    $groupPaths[$name] = $groupsDn
}
if ($Layout -eq 'Geographic')
{
    # Keep the existing group identities while placing them in city OUs.
    $groupPaths["$Prefix-Engineering"] = $sites['London'].Groups
    $groupPaths["$Prefix-FileReaders"] = $sites['Zurich'].Groups
    if ($ExtendedScenarios)
    {
        $groupPaths["$Prefix-Operations"] = $sites['Singapore'].Groups
        $groupPaths["$Prefix-Finance"] = $sites['New York'].Groups
        $groupPaths["$Prefix-Empty"] = $sites['Sydney'].Groups
    }

    # Each city gets a local group for its employees and contractors.
    foreach ($site in $sites.Values)
    {
        $name = "$Prefix-$($site.Code)-Users"
        $groupNames += $name
        $groupPaths[$name] = $site.Groups
    }
}

foreach ($name in $groupNames)
{
    $groupPath = $groupPaths[$name]
    $lookup = @{
        Filter      = "SamAccountName -eq '$name'"
        SearchBase  = $groupPath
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
            Path           = $groupPath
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

$engineering = $groups["$Prefix-Engineering"]
$fileReaders = $groups["$Prefix-FileReaders"]
$engineeringStaff = @($people | Where-Object { $_.Department -eq 'Engineering' -and $_.Role -eq 'Staff' } | Select-Object -ExpandProperty Account)
$memberships = @(
    foreach ($account in $engineeringStaff)
    {
        @{ Group = $engineering; Member = $users[$account] }
    }
    @{ Group = $fileReaders; Member = $engineering }
    @{ Group = $fileReaders; Member = $users["$accountPrefix-eng-lead"] }

    if ($Layout -eq 'Geographic')
    {
        foreach ($person in $people)
        {
            if ($person.City)
            {
                $code = $sites[$person.City].Code
                @{ Group = $groups["$Prefix-$code-Users"]; Member = $users[$person.Account] }
            }
        }
    }

    if ($ExtendedScenarios)
    {
        # Group membership is a deliberately independent fixture. The first
        # Operations staff member has no additional fixture group memberships.
        foreach ($person in $people)
        {
            if ($person.Role -ne 'Staff')
            {
                continue
            }

            switch -Wildcard ($person.Account)
            {
                "$accountPrefix-ops-01" { break }
                "$accountPrefix-ops-*"  { @{ Group = $groups["$Prefix-Operations"]; Member = $users[$person.Account] } }
                "$accountPrefix-fin-*"  { @{ Group = $groups["$Prefix-Finance"]; Member = $users[$person.Account] } }
            }
        }
    }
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
$expectedGroups = @(
    foreach ($name in $groupNames)
    {
        $group = $groups[$name]
        [pscustomobject]@{
            Name = $name
            Path = $groupPaths[$name]
            DirectMembers = @($memberships | Where-Object { $_.Group.DistinguishedName -eq $group.DistinguishedName } | ForEach-Object {
                if ($_.Member.SamAccountName)
                {
                    $_.Member.SamAccountName
                }
                else
                {
                    # The only nested group in the fixture is Engineering.
                    "$Prefix-Engineering"
                }
            })
        }
    }
)

[pscustomobject]@{
    Domain              = $domain.DNSRoot
    Seed                = $Seed
    RootOU              = $rootDn
    Prefix              = $Prefix
    Layout              = $Layout
    Sites               = @($sites.Values)
    UserCount           = $UserCount
    ContractorCount     = $ContractorCount
    ServiceAccountCount = $ServiceAccountCount
    UsersWithoutManager = $UsersWithoutManager
    AccountsWithoutManager = @($people | Where-Object { -not $_.Manager } | Select-Object -ExpandProperty Account)
    ExtendedScenarios   = [bool]$ExtendedScenarios
    Groups              = $expectedGroups
    Users               = $people
    FileReadersDirect   = @("$Prefix-Engineering", "$accountPrefix-eng-lead")
    FileReadersExpanded = @("$accountPrefix-eng-lead") + $engineeringStaff
}
