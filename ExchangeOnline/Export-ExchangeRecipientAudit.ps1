param (
    [string[]]$Prefixes = @("ORG-*", "DEPT-*"),
    [string]$OutputPath = "$env:USERPROFILE\Downloads\Exchange_Audit_$(Get-Date -Format 'yyyyMMdd_HHmm').csv"
)

$SenderCache = @{}
$Results = [System.Collections.Generic.List[PSObject]]::new()

function Test-MatchesPrefix {
    param ($Item, [string[]]$Patterns)
    foreach ($Pattern in $Patterns) {
        if ($Item.DisplayName -like $Pattern -or $Item.PrimarySmtpAddress -like $Pattern) {
            return $true
        }
    }
    return $false
}

function Get-AcceptSummary {
    param ($Obj)
    $AllowedSenders = @()

    if ($Obj.AcceptMessagesOnlyFromWithDisplayNames) {
        $AllowedSenders += $Obj.AcceptMessagesOnlyFromWithDisplayNames
    }
    if ($Obj.AcceptMessagesOnlyFromDLMembersWithDisplayNames) {
        $AllowedSenders += $Obj.AcceptMessagesOnlyFromDLMembersWithDisplayNames
    }

    if ($AllowedSenders.Count -eq 0) {
        $RawSenders = @($Obj.AcceptMessagesOnlyFrom) + @($Obj.AcceptMessagesOnlyFromDLMembers) | Where-Object { $_ } | Select-Object -Unique
        foreach ($Id in $RawSenders) {
            if (-not $SenderCache.ContainsKey($Id)) {
                $Rec = Get-Recipient -Identity $Id -ErrorAction SilentlyContinue
                $SenderCache[$Id] = if ($Rec) { "$($Rec.DisplayName) <$($Rec.PrimarySmtpAddress)>" } else { $Id }
            }
            $AllowedSenders += $SenderCache[$Id]
        }
    }

    $AuthScope = if ($Obj.RequireSenderAuthenticationEnabled) { "Internal only" } else { "Internal & External" }
    if ($AllowedSenders.Count -gt 0) {
        return "$AuthScope — Restricted to: $($AllowedSenders -join '; ')"
    }
    return "$AuthScope — Everyone (Unrestricted)"
}

$DistGroups = Get-DistributionGroup -ResultSize Unlimited -IncludeAcceptMessagesOnlyFromSendersOrMembersWithDisplayNames | Where-Object {
    Test-MatchesPrefix -Item $_ -Patterns $Prefixes
}

foreach ($Group in $DistGroups) {
    $Members = Get-DistributionGroupMember -Identity $Group.Identity -ResultSize Unlimited
    $MemberList = if ($Members) { ($Members | ForEach-Object { "$($_.DisplayName) <$($_.PrimarySmtpAddress)>" }) -join "; " } else { "No members" }
    $TypeLabel = if ($Group.RecipientTypeDetails -eq "MailUniversalSecurityGroup") { "Mail-Enabled Security Group" } else { "Distribution Group" }

    $Results.Add([PSCustomObject]@{
        "Display Name"         = $Group.DisplayName
        "Email"                = $Group.PrimarySmtpAddress
        "Type"                 = $TypeLabel
        "Assignment"           = "Static"
        "Hidden in GAL"        = $Group.HiddenFromAddressListsEnabled
        "Accept Messages From" = Get-AcceptSummary -Obj $Group
        "Members"              = $MemberList
    })
}

$M365Groups = Get-UnifiedGroup -ResultSize Unlimited | Where-Object {
    Test-MatchesPrefix -Item $_ -Patterns $Prefixes
}

foreach ($Group in $M365Groups) {
    $Members = Get-UnifiedGroupLinks -Identity $Group.Identity -LinkType Members -ResultSize Unlimited
    $MemberList = if ($Members) { ($Members | ForEach-Object { "$($_.DisplayName) <$($_.PrimarySmtpAddress)>" }) -join "; " } else { "No members" }

    $Results.Add([PSCustomObject]@{
        "Display Name"         = $Group.DisplayName
        "Email"                = $Group.PrimarySmtpAddress
        "Type"                 = "Microsoft 365 Group"
        "Assignment"           = "Static"
        "Hidden in GAL"        = $Group.HiddenFromAddressListsEnabled
        "Accept Messages From" = Get-AcceptSummary -Obj $Group
        "Members"              = $MemberList
    })
}

$SharedMailboxes = Get-Mailbox -RecipientTypeDetails SharedMailbox -ResultSize Unlimited | Where-Object {
    Test-MatchesPrefix -Item $_ -Patterns $Prefixes
}

foreach ($Mbx in $SharedMailboxes) {
    $FullAccess = (Get-MailboxPermission -Identity $Mbx.Identity | Where-Object {
        $_.User -notlike "NT AUTHORITY\*" -and $_.User -notlike "S-1-5-*" -and $_.IsInherited -eq $false -and $_.AccessRights -contains "FullAccess"
    }).User

    $SendAs = (Get-RecipientPermission -Identity $Mbx.Identity | Where-Object {
        $_.Trustee -notlike "NT AUTHORITY\*" -and $_.Trustee -notlike "S-1-5-*" -and $_.AccessRights -contains "SendAs"
    }).Trustee

    $SendOnBehalf = $Mbx.GrantSendOnBehalfTo | ForEach-Object {
        $Rec = Get-Recipient -Identity $_ -ErrorAction SilentlyContinue
        if ($Rec) { $Rec.PrimarySmtpAddress } else { $_ }
    }

    $MemberSections = @()
    if ($FullAccess)   { $MemberSections += "Full Access: $($FullAccess -join ', ')" }
    if ($SendAs)       { $MemberSections += "Send As: $($SendAs -join ', ')" }
    if ($SendOnBehalf) { $MemberSections += "Send on Behalf: $($SendOnBehalf -join ', ')" }

    $MembersText = if ($MemberSections.Count -gt 0) { $MemberSections -join " | " } else { "No delegated users" }

    $Results.Add([PSCustomObject]@{
        "Display Name"         = $Mbx.DisplayName
        "Email"                = $Mbx.PrimarySmtpAddress
        "Type"                 = "Shared Mailbox"
        "Assignment"           = "Static"
        "Hidden in GAL"        = $Mbx.HiddenFromAddressListsEnabled
        "Accept Messages From" = Get-AcceptSummary -Obj $Mbx
        "Members"              = $MembersText
    })
}

$Results | Sort-Object "Type", "Display Name" | Export-Csv -Path $OutputPath -NoTypeInformation -Encoding UTF8
Write-Host "Exported $($Results.Count) records to: $OutputPath" -ForegroundColor Green
