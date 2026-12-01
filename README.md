# AD Lab Automation

PowerShell scripts for seeding and verifying repeatable Active Directory lab datasets.

The first script takes an existing AD DS lab and gives you a small directory with known reporting lines and group membership. Use it to try out directory queries and automation against synthetic data.

## Scripts

| Script | Purpose |
| --- | --- |
| [New-ADLabDataset.ps1](scripts/New-ADLabDataset.ps1) | Create nested OUs, 25 disabled test users, manager links, and a nested group scenario. Return a manifest of the expected dataset. |

## Seed a lab

Use a disposable AD DS domain, a writable domain controller, and a Windows machine with the PowerShell ActiveDirectory module. The account running the script needs permission to create OUs, users, and groups in the target scope and update their relationships. Run from the repository root and substitute your lab values.

```powershell
$lab = @{
    Server    = 'dc01.adlab.test'
    LabDomain = 'adlab.test'
    Seed      = 42
}

$expected = .\scripts\New-ADLabDataset.ps1 @lab
$expected | ConvertTo-Json -Depth 5 | Set-Content -Path ./svlab-expected.json
```

The script checks the server’s domain before writing. It creates `SVLab` at the domain root, with `People/Employees`, `People/Contractors`, and `Groups` beneath it. It sets up the OU structure so you can experiment with Group Policy and delegation separately.

## What to expect

- **People.** 24 employees across Engineering, Operations, and Finance, plus one Operations contractor. Display names and staff job titles are generated from the seed. Account IDs stay stable across seeds. New accounts start disabled.
- **Reporting lines.** Each department’s staff report to a lead, and the lead reports to a department head. The Operations contractor reports to the Operations lead.
- **Group membership.** `SVLab-FileReaders` contains the Engineering lead and the `SVLab-Engineering` group directly. A recursive query returns seven users, the lead and six Engineering staff.
- **Manifest.** The JSON records the intended users, managers, and membership results. Check the actual directory separately, especially after making changes of your own.

Rerun with the same seed and PowerShell runtime to reuse marked objects, restore assigned manager links, and add missing group memberships. Existing account attributes, department heads’ manager fields, and extra memberships are preserved. A conflicting object at a fixture location or a directory error stops the run. Earlier successful writes remain in AD. To try a different seed, start in a fresh lab or restore a snapshot taken before seeding.

## Verification status

The script passed PowerShell syntax checks and a mocked AD run, including a second run that made no additional writes. A run against a real Windows AD domain is still pending.

## License

See [LICENSE](LICENSE).
