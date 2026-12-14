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
$lab.UserCount = 500
$lab.ContractorCount = 20
$lab.ServiceAccountCount = 15
$lab.UsersWithoutManager = 10

$expected = .\scripts\New-ADLabDataset.ps1 @lab
```

This creates 480 employees, 20 contractors and 15 service accounts. There are 10 additional employees without managers, on top of the three department heads and 15 service accounts.

The script creates SVLab at the domain root, with People/Employees, People/Contractors, and Groups beneath it. Service Accounts is created when requested. Staff are distributed evenly across Engineering, Operations and Finance, with any remainder assigned in that order. Stable account IDs are also used as the CN to allow duplicate display names. Contractors report to the Operations lead. The default FileReaders scenario still has two direct members and seven recursive users; larger datasets adjust group membership automatically.

## Reruns and verification

Run with the same configuration and PowerShell runtime to reuse marked objects, restore assigned manager links and add missing group memberships. Existing attributes, unassigned manager fields and extra memberships remain untouched. The returned manifest describes intended state, not a fresh directory inventory.

The dataset marker includes all generation parameters. Existing v2 datasets or a different configuration are deliberately rejected. Use a fresh lab or restore a pre-seeding snapshot; no automatic migration, deletion or resizing is performed. A directory error stops the run; earlier successful writes remain in AD.

The script is [New-ADLabDataset.ps1](scripts/New-ADLabDataset.ps1). See the mocked smoke test in tests for local verification. A real Windows AD domain run is still pending.

## License

See [LICENSE](LICENSE).
