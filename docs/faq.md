# FAQ

Answers to errors and questions that come up when running Veeam Health Check. For setup problems, start with [Troubleshooting](getting-started.md#troubleshooting).

## PowerShell module requires update to match server version

**Symptom**

The run stops during collection with:

```
Write-Error: Cannot connect to backup server because local PowerShell module requires update to match server version.
ERROR  Script execution has failed. Exiting program. See log for details:
       C:\temp\vHC\Original\Log\Job.HealthCheck_<timestamp>.log
```

**Cause**

This message comes from Veeam's `Connect-VBRServer` cmdlet, not from Health Check. Health Check always loads the `Veeam.Backup.PowerShell` module from the machine it runs on, and that module ships with the Veeam Backup & Replication Console. When the console on that machine is an older build than the backup server, the module refuses to connect.

This happens with remote runs too: `/remote /host=<server>` only changes which server Health Check connects to, not which module it loads. A common trigger is a backup server patched to a newer cumulative patch while the console on the jump box was not.

**Fix**

Do one of these, then run Health Check again:

1. Upgrade the Veeam Backup & Replication Console on the machine running Health Check to the server's exact build, patches and hotfixes included.
2. Run Health Check on the backup server itself.

**Check the versions**

On the machine running Health Check:

```powershell
Get-Module Veeam.Backup.PowerShell -ListAvailable | Select-Object Version
```

Compare it with the server build shown in the console under **Help > About** while connected to the backup server. The two must match.
