#Requires -Version 5.1

function Get-VhcEntraId {
    <#
    .Synopsis
        Collects Entra ID (Azure AD) tenant, log backup job, and tenant backup job data.
        Exports _entraTenants.csv, _entraLogJob.csv, _entraTenantJob.csv.
        Each Entra cmdlet has its own try/catch: they throw on environments without an
        Entra tenant configured, and the job cmdlets can throw for an unrelated broken job.
    #>
    [CmdletBinding()]
    param()

    $message          = "Collecting Entra ID info..."
    $entraIDTenant    = $null
    $entraIdLogJobs   = $null
    $entraIdTenantJobs = $null
    Write-LogFile $message

    # Each cmdlet gets its own try/catch: the job cmdlets enumerate VBR jobs and
    # can throw for an unrelated broken job (seen on a lab: "Failed to wrap nas
    # backup job [id]: Backup repository 'id' was not found"), which must not
    # discard what the other cmdlets returned. The tenant call stays the gate:
    # when it throws (no Entra support or tenant) the rest are skipped, as before.
    $tenantOk = $true
    try {
        $entraIDTenant = @(Get-VBREntraIDTenant | Where-Object { $_ } | ForEach-Object {
            [pscustomobject][ordered]@{
                tenantName    = $_.Name
                CacheRepoName = $_.cacherepository.name
            }
        })
    } catch {
        $tenantOk = $false
        Write-LogFile ($message + "FAILED!")
        Write-LogFile "Error on Entra ID collection. $($_.Exception.Message)" -LogLevel "ERROR"
        Add-VhciModuleError -CollectorName 'EntraId' -ErrorMessage $_.Exception.Message
    }

    if ($tenantOk) {
        $failed = $false
        try {
            $entraIdLogJobs = @(Get-VBREntraIDLogsBackupJob | Where-Object { $_ } | ForEach-Object {
                [pscustomobject][ordered]@{
                    Name                   = $_.Name
                    Tenant                 = $_.BackupObject.Tenant.Name
                    shortTermRetType       = $_.Name
                    ShortTermRepo          = $_.ShortTermBackupRepository.Name
                    ShortTermRepoRetention = $_.ShortTermRetentionPeriod
                    CopyModeEnabled        = $_.EnableCopyMode
                    SecondaryTarget        = $_.SecondaryTarget
                }
            })
        } catch {
            $failed = $true
            Write-LogFile "Error on Entra ID collection (Get-VBREntraIDLogsBackupJob). $($_.Exception.Message)" -LogLevel "ERROR"
            Add-VhciModuleError -CollectorName 'EntraId' -ErrorMessage $_.Exception.Message
        }

        try {
            $entraIdTenantJobs = @(Get-VBREntraIDTenantBackupJob | Where-Object { $_ } | ForEach-Object {
                [pscustomobject][ordered]@{
                    Name            = $_.Tenant.Name
                    RetentionPolicy = $_.RetentionPolicy
                }
            })
        } catch {
            $failed = $true
            Write-LogFile "Error on Entra ID collection (Get-VBREntraIDTenantBackupJob). $($_.Exception.Message)" -LogLevel "ERROR"
            Add-VhciModuleError -CollectorName 'EntraId' -ErrorMessage $_.Exception.Message
        }

        if ($failed) { Write-LogFile ($message + "PARTIAL") } else { Write-LogFile ($message + "DONE") }
    }

    $entraIdLogJobs  | Export-VhciCsv -FileName '_entraLogJob.csv'
    $entraIDTenant   | Export-VhciCsv -FileName '_entraTenants.csv'
    $entraIdTenantJobs | Export-VhciCsv -FileName '_entraTenantJob.csv'
}
