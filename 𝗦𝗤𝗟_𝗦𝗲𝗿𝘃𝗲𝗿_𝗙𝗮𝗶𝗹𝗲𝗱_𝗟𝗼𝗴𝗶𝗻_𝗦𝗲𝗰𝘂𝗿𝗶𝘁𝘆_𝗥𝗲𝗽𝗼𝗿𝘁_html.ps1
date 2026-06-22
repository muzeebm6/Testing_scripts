<#
.SYNOPSIS
    SQL Failed Login Security Report
#>

# ==========================================
# CONFIGURATION
# ==========================================
$Instances = @(
    "PVWSQL01\PVWSQL01"
)

$HoursBack  = 96   # <--- Change this to 24, 48, 72, etc.
$ReportPath = "$env:USERPROFILE\Desktop\SQL_Failed_Logins_Report.html"

# ==========================================
# T-SQL SCRIPT
# ==========================================
$TSqlQuery = @"
DECLARE @Errors TABLE (LogDate DATETIME, ProcessInfo NVARCHAR(50), Text NVARCHAR(MAX));
DECLARE @LogNum INT = 0;
DECLARE @NumLogs INT;
CREATE TABLE #EnumLogs (LogNum INT, LogDate DATETIME, LogSize INT);

INSERT INTO #EnumLogs EXEC sp_enumerrorlogs;
SELECT @NumLogs = MAX(LogNum) FROM #EnumLogs;

WHILE @LogNum <= @NumLogs
BEGIN
    BEGIN TRY
        INSERT INTO @Errors
        EXEC xp_readerrorlog @LogNum, 1, N'Login failed';
    END TRY
    BEGIN CATCH END CATCH;
    SET @LogNum = @LogNum + 1;
END

SELECT LogDate, Text 
FROM @Errors 
WHERE LogDate >= DATEADD(hour, -$HoursBack, GETDATE())
ORDER BY LogDate DESC;
"@

# ==========================================
# PROCESSING
# ==========================================
$MasterResults = @()
$FailedConnections = 0

Write-Host "Starting SQL Failed Login Check for the last $HoursBack hours..." -ForegroundColor Cyan

foreach ($Instance in $Instances) {
    Write-Host "Checking $Instance..." -NoNewline
    
    $ServerName = if ($Instance -match "\\") { ($Instance -split "\\")[0] } else { $Instance }
    $InstanceName = if ($Instance -match "\\") { ($Instance -split "\\")[1] } else { "MSSQLSERVER (Default)" }

    $ConnectionString = "Server=$Instance;Database=master;Integrated Security=True;Connect Timeout=5;"
    $Connection = New-Object System.Data.SqlClient.SqlConnection($ConnectionString)
    $Command = New-Object System.Data.SqlClient.SqlCommand($TSqlQuery, $Connection)
    
    try {
        $Connection.Open()
        $Reader = $Command.ExecuteReader()
        
        $InstanceEvents = 0
        while ($Reader.Read()) {
            $LogDate = $Reader["LogDate"]
            $ErrorText = $Reader["Text"]

            $UserMatch = [regex]::Match($ErrorText, "for user '(.*?)'\.")
            $IpMatch   = [regex]::Match($ErrorText, "\[CLIENT: (.*?)\]")

            $LoginAttempted = if ($UserMatch.Success) { $UserMatch.Groups[1].Value } else { "Unknown" }
            $ClientIp = if ($IpMatch.Success) { $IpMatch.Groups[1].Value } else { "Local/Unknown" }

            $MasterResults += [PSCustomObject]@{
                ServerName     = $ServerName.ToUpper()
                InstanceName   = $InstanceName.ToUpper()
                Timestamp      = $LogDate.ToString("yyyy-MM-dd HH:mm:ss")
                LoginAttempted = $LoginAttempted
                ClientIP       = $ClientIp
                ErrorMessage   = $ErrorText
            }
            $InstanceEvents++
        }
        Write-Host " [$InstanceEvents events found]" -ForegroundColor Green
    }
    catch {
        Write-Host " [Failed to connect]" -ForegroundColor Red
        $FailedConnections++
    }
    finally {
        if ($Connection.State -eq 'Open') { $Connection.Close() }
    }
}

# ==========================================
# CALCULATE KPIs
# ==========================================
$TotalServers = ($MasterResults.ServerName | Select-Object -Unique).Count
$TotalInstances = $Instances.Count - $FailedConnections
$TotalFails = $MasterResults.Count
$UniqueLogins = ($MasterResults.LoginAttempted | Select-Object -Unique).Count
$UniqueIPs = ($MasterResults.ClientIP | Select-Object -Unique).Count
$DateString = Get-Date -Format "dd-MMM-yyyy HH:mm"

# ==========================================
# GENERATE HTML
# ==========================================
Write-Host "Generating HTML Report..." -ForegroundColor Cyan

$HtmlRows = ""
foreach ($Row in $MasterResults) {
    $IpClass = if ($Row.ClientIP -match "<local machine>") { "badge-local" } else { "badge-ip" }
    $UserClass = if ($Row.LoginAttempted -eq "sa") { "text-danger fw-bold" } else { "" }

    $HtmlRows += "<tr>
        <td>$($Row.ServerName)</td>
        <td>$($Row.InstanceName)</td>
        <td>$($Row.Timestamp)</td>
        <td class='$UserClass'>$($Row.LoginAttempted)</td>
        <td><span class='$IpClass'>$($Row.ClientIP)</span></td>
        <td style='font-size: 0.85em; color: #555;' title='$($Row.ErrorMessage)'>$($Row.ErrorMessage)</td>
    </tr>"
}

$HTML = @"
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <title>SQL Failed Login Security Report</title>
    <link href="https://cdn.jsdelivr.net/npm/bootstrap@5.3.0/dist/css/bootstrap.min.css" rel="stylesheet">
    <link href="https://cdn.datatables.net/1.13.6/css/dataTables.bootstrap5.min.css" rel="stylesheet">
    <style>
        body { background-color: #f4f6f9; font-family: 'Segoe UI', Tahoma, Geneva, Verdana, sans-serif; }
        .header-bar { background-color: #1a365d; color: white; padding: 15px 20px; border-radius: 8px 8px 0 0; display: flex; justify-content: space-between; align-items: center;}
        .kpi-container { display: flex; gap: 10px; padding: 20px 0; }
        .kpi-box { flex: 1; background-color: #2b4c7e; color: white; border-radius: 8px; padding: 15px; text-align: center; box-shadow: 0 4px 6px rgba(0,0,0,0.1); }
        .kpi-box h2 { margin: 0; font-weight: bold; font-size: 2rem; }
        .kpi-box span { font-size: 0.85rem; text-transform: uppercase; letter-spacing: 1px; }
        .table-container { background: white; padding: 20px; border-radius: 8px; box-shadow: 0 4px 6px rgba(0,0,0,0.05); }
        .badge-ip { background-color: #0d6efd; color: white; padding: 4px 8px; border-radius: 12px; font-size: 0.8em; }
        .badge-local { background-color: #6c757d; color: white; padding: 4px 8px; border-radius: 12px; font-size: 0.8em; }
        table thead { background-color: #1a365d; color: white; }
    </style>
</head>
<body class="container-fluid py-4">

    <div class="header-bar">
        <h4 class="m-0">🗄️ SQL Pulse</h4>
        <h5 class="m-0">🔒 Failed Login Security Report — Last $HoursBack Hours</h5>
        <small>$DateString</small>
    </div>

    <div class="kpi-container">
        <div class="kpi-box"><h2>$TotalServers</h2><span>Servers Processed</span></div>
        <div class="kpi-box"><h2>$TotalInstances</h2><span>Instances Checked</span></div>
        <div class="kpi-box"><h2>$TotalFails</h2><span>Failed Login Events</span></div>
        <div class="kpi-box"><h2>$UniqueLogins</h2><span>Unique Logins Tried</span></div>
        <div class="kpi-box"><h2>$UniqueIPs</h2><span>Unique Source IPs</span></div>
        <div class="kpi-box" style="background-color: #1a365d;"><h2>${HoursBack}h</h2><span>Lookback Window</span></div>
    </div>

    <div class="table-container">
        <table id="reportTable" class="table table-hover table-striped align-middle">
            <thead>
                <tr>
                    <th>Server Name</th>
                    <th>Instance Name</th>
                    <th>Timestamp (Local)</th>
                    <th>Login Attempted</th>
                    <th>Client IP Address</th>
                    <th>Full Error Message (Hover to view)</th>
                </tr>
            </thead>
            <tbody>
                $HtmlRows
            </tbody>
        </table>
    </div>

    <script src="https://code.jquery.com/jquery-3.7.0.min.js"></script>
    <script src="https://cdn.datatables.net/1.13.6/js/jquery.dataTables.min.js"></script>
    <script src="https://cdn.datatables.net/1.13.6/js/dataTables.bootstrap5.min.js"></script>
    <script>
        `$(document).ready(function() {
            `$('#reportTable').DataTable({
                "order": [[ 2, "desc" ]],
                "pageLength": 25,
                "language": { "search": "Global Search:" }
            });
        });
    </script>
</body>
</html>
"@

$HTML | Out-File -FilePath $ReportPath -Encoding UTF8
Write-Host "Report saved to: $ReportPath" -ForegroundColor Green
Invoke-Item $ReportPath