# Add multiple members to a Distribution Group

param(
    [Parameter(Mandatory)]
    [string]$GroupName
)

$Members = @(
    "user1@example.com",
    "user2@example.com",
    "user3@example.com"
)

foreach ($Member in $Members) {
    try {
        Write-Host "[INFO] Adding '$Member' to '$GroupName'..." -ForegroundColor Yellow

        Add-DistributionGroupMember `
            -Identity $GroupName `
            -Member $Member `
            -BypassSecurityGroupManagerCheck `
            -ErrorAction Stop

        Write-Host "[SUCCESS] Added '$Member' to '$GroupName'." -ForegroundColor Green
    }
    catch {
        Write-Host "[ERROR] Failed to add '$Member'. $($_.Exception.Message)" -ForegroundColor Red
    }
}
