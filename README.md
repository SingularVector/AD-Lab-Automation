# AD Lab Automation

PowerShell scripts for seeding and verifying repeatable Active Directory lab datasets.

The seed script takes an existing AD DS lab and creates synthetic accounts, reporting lines and group membership for directory queries and automation experiments.

## Seed a lab

Use a disposable AD DS domain, a writable domain controller, and a Windows machine with the PowerShell ActiveDirectory module. The account running the script needs permission to create OUs, users, groups and relationships in the target scope. Run from the repository root and substitute your lab values.

```powershell
$lab = @{
    Server    = 'dc01.adlab.test'
    LabDomain = 'adlab.test'
    Seed      = 42
}

$expected = .\scripts\New-ADLabDataset.ps1 @lab
$expected | ConvertTo-Json -Depth 5 | Set-Content -Path ./svlab-expected.json
```

The default remains 25 human accounts (24 employees and one contractor). All new accounts are disabled, including service accounts. No passwords are generated. The script checks the server's domain before writing.

## Choose a dataset size

| Parameter | Default | Meaning |
| --- | --- | --- |
| UserCount | 25 | Human accounts, including contractors; 9–10,000 |
| ContractorCount | 1 | Contractors included within UserCount |
| ServiceAccountCount | 0 | Additional ordinary AD user objects representing service accounts; not gMSAs |
| UsersWithoutManager | 0 | Additional non-management employees without a manager |
| Seed | 42 | Repeatable generation with the same PowerShell runtime |

Reserve at least nine employees (three heads, three leads and at least one ordinary employee per department). UsersWithoutManager cannot exceed the number of ordinary employees. Counts may be zero where applicable.

```powershell
$lab.UserCount = 501
$lab.ContractorCount = 20
$lab.ServiceAccountCount = 15
$lab.UsersWithoutManager = 10

$expected = .\scripts\New-ADLabDataset.ps1 @lab
```

This creates 481 employees, 20 contractors and 15 service accounts. There are 10 additional employees without managers, on top of the three department heads and 15 service accounts.

The script creates SVLab at the domain root, with People/Employees, People/Contractors, and Groups beneath it. Service Accounts is created when requested. Staff are distributed evenly across Engineering, Operations and Finance, with any remainder assigned in that order. Human account names use the surname, given name format. When names repeat within an OU, later accounts have their account ID appended to the CN. Their display names still match. Contractors report to the Operations lead. The default FileReaders scenario still has two direct members and seven recursive users; larger datasets adjust group membership automatically.

## Name the fixture

The default prefix is `SVLab`. Set `Prefix` to create a separate fixture with a different root OU, account names, UPN local parts and group names:

```powershell
$expected = .\scripts\New-ADLabDataset.ps1 @lab -Prefix DemoLab
```

This uses `OU=DemoLab`, logon names such as `demolab-eng-01` and groups such as `DemoLab-FileReaders`. The prefix accepts one to seven ASCII letters or digits and must start with a letter. The length keeps generated user logon names within 20 characters. Use the same prefix on reruns. A different prefix creates a separate fixture and leaves the earlier one in place.

## Geographic layout

The default `-Layout Simple` uses the existing tree. For OU-scoped reporting and cross-city relationships, run the seeder against a fresh lab with:

```powershell
$expected = .\scripts\New-ADLabDataset.ps1 @lab -Layout Geographic
```

Geographic mode creates `SVLab/Sites/<region>/<city>`. Each city has `People/Employees`, `People/Contractors` and its own `Groups` OU.

| Region | Cities |
| --- | --- |
| Europe | Zurich, London |
| America | New York, Toronto |
| Asia | Singapore, Tokyo |
| Oceania | Sydney, Auckland |

The seed determines a repeatable city order for distributing people. Small populations can leave some city OUs empty. Human accounts have an `Office` matching their city and services stay in the root Service Accounts OU when requested. The manifest reports the layout, site paths and city assignments.

Each city has an `SVLab-<City>-Users` group containing its employees and contractors. The existing FileReaders group lives in Zurich and nests the Engineering group from London. Engineering staff can be in any city. The first Engineering employee is placed in London and the Engineering lead in Zurich, so the manager link spans cities when that employee is assigned a manager. Extended mode puts the two deliberate duplicate display names in the same London employees OU.

Switch layouts using a fresh lab or a pre-seeding snapshot. The script rejects a layout mismatch before writing to the existing fixture.

## Extended test scenarios

Use `-ExtendedScenarios` on a fresh dataset for identity lifecycle and directory reporting experiments. If you already ran the seed command above, restore a pre-seeding snapshot or use a fresh lab before adding this switch.

```powershell
$expected = .\scripts\New-ADLabDataset.ps1 @lab -ExtendedScenarios
```

This optional profile adds synthetic employee IDs, employee types, company, office locations and email addresses under the reserved example.test domain. Service accounts remain without personal/HR attributes. It guarantees these cases (including in a minimum-size dataset):

| Scenario | Expected result |
| --- | --- |
| Duplicate display name | svlab-eng-01 and svlab-ops-01 share a display name but have unique account IDs and CNs |
| Missing department | svlab-ops-01 |
| Missing title | svlab-fin-01 |
| Excluded from the Operations group | svlab-ops-01 (Geographic mode still adds the city group, and the standard AD primary group still applies) |
| Empty group | SVLab-Empty |
| Additional department groups | SVLab-Operations and SVLab-Finance contain staff, excluding svlab-ops-01 |

The manifest includes direct memberships for every fixture group. The original nested FileReaders scenario remains unchanged for the default dataset. All new accounts still start disabled.

## Reruns and verification

Run with the same configuration and PowerShell runtime to reuse marked objects, restore assigned manager links and add missing group memberships. Existing attributes, unassigned manager fields and extra memberships remain untouched. The returned manifest describes intended state, not a fresh directory inventory.

The dataset marker includes all generation parameters. Existing v2 datasets or a different configuration are deliberately rejected. Use a fresh lab or restore a pre-seeding snapshot; no automatic migration, deletion or resizing is performed. A directory error stops the run; earlier successful writes remain in AD.

Run the [mocked smoke test](tests/Test-ADLabDataset.ps1) in a fresh PowerShell process:

```powershell
pwsh -NoProfile -File ./tests/Test-ADLabDataset.ps1
```

For live AD checks for the default, extended and Geographic profiles, see [Verify the seed in a lab domain](docs/verify-lab-dataset.md).

## License

See [LICENSE](LICENSE).
