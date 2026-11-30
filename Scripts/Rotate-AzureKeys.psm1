<#
.SYNOPSIS
    Rotate Azure Access Keys and update Key Vault secrets
.DESCRIPTION
    Module contain functions to update Key Vault secrets and rotate access keys for the following Azure resources; Storage Accounts, App Configuration, CosmosDB, SignalR, Azure Cache for Redis, Azure Search, Azure Service Bus, Event Hub Namespace and Event Hubs
.OUTPUTS
    None
.NOTES
    Version 1.0
#>

#Retry Function
function Retry-Command {
    [CmdletBinding()]
    param (
        [parameter(Mandatory, ValueFromPipeline)] 
        [ValidateNotNullOrEmpty()]
        [scriptblock] $ScriptBlock,
        [int] $RetryCount = 3,
        [int] $TimeoutInSecs = 10,
        [bool] $ExitNotWarningOnError = $true,
        [string] $SuccessMessage = "Command executed successfuly.",
        [string] $FailureMessage = "Failed to execute the command."
        )
        process {
        $Attempt = 1
        $RunFlag = $true
        do {
            try {
                $PreviousPreference = $ErrorActionPreference
                $ErrorActionPreference = 'Stop'
                Write-Host "Trying Command...$ScriptBlock"
                Invoke-Command -scriptBlock $ScriptBlock -OutVariable Result    
                $ErrorActionPreference = $PreviousPreference
                Write-Host "$SuccessMessage `n" -ForegroundColor Green
                $RunFlag = $false
            }
            catch {
                if ($Attempt -gt $RetryCount) {
                    Write-host "$FailureMessage! Total retry attempts: $RetryCount" -ForegroundColor Red
                    Write-host "Command attemped..  $ScriptBlock" -ForegroundColor Red
                    Write-host "[Error Message] $($_.exception.message) `n"  -ForegroundColor Red
                    if ($ExitNotWarningOnError) {
                        Exit 1
                    }
                    else {
                        Write-Host "##vso[task.LogIssue type=warning;]Issue with Key Vault Secret... $secretName"
                    }
                    $RunFlag = $false
                }
                else {
                    Write-host "[$Attempt/$RetryCount] $FailureMessage. Retrying in $TimeoutInSecs seconds..." -ForegroundColor Red
                    Start-Sleep -Seconds $TimeoutInSecs
                    $Attempt = $Attempt + 1
                }
            }
        }
        While ($RunFlag)
    }
}

#Update Key Vault Secret Function
function Add-KeyVaultSecret($secretName, $newAccessKeyValue) {
    Write-Host "Atempting to update Secret: $secretName"
    $secretvalue = ConvertTo-SecureString "$newAccessKeyValue" -AsPlainText -Force
    Retry-Command -ScriptBlock {Set-AzKeyVaultSecret -VaultName $keyVaultName -Name $secretName -SecretValue $secretvalue} -ExitNotWarningOnError $false
}

#Regenerate Azure Resource Keys Functions
function Update-StorageKeys{
    param(
        [Parameter(Mandatory=$true)]
        [string] $storageAccountName,
        [string] $TargetResourceGroup
    )
    $return = @{}
    Write-Host "Regenerating keys for $storageAccountName"
    Retry-Command -ScriptBlock {New-AzStorageAccountKey -ResourceGroupName $TargetResourceGroup -Name $storageAccountName -KeyName key1}
    Retry-Command -ScriptBlock {New-AzStorageAccountKey -ResourceGroupName $TargetResourceGroup -Name $storageAccountName -KeyName key2}
    Write-Host "Obtaining Keys......"
    $return.primaryStrAccKeyValue = Retry-Command -ScriptBlock { ((Get-AzStorageAccountKey -ResourceGroupName $TargetResourceGroup -AccountName $storageAccountName | Where-Object KeyName -eq key1).value)}
    $return.secondaryStrAccKeyValue = Retry-Command -ScriptBlock {((Get-AzStorageAccountKey -ResourceGroupName $TargetResourceGroup -AccountName $storageAccountName | Where-Object KeyName -eq key2).value)}
    return $return
}

function Update-AppConfigurationKeys {
    param(
        [Parameter(Mandatory=$true)]
        [string] $AppConfig,
        [string] $TargetResourceGroup
    )
    $return = @{}
    Write-Host "Regenerating keys for $AppConfig"
    #Regenerate keys and obtain them
    $IDCreds = Retry-Command -ScriptBlock {Get-AzAppConfigurationStoreKey -Name $AppConfig -ResourceGroupName $TargetResourceGroup -ErrorAction stop}
    $return.AppConfigPriConnStr = Retry-Command -ScriptBlock {(New-AzAppConfigurationStoreKey -ResourceGroupName $TargetResourceGroup -Name $AppConfig -ID ($IDCreds | Where-Object Name -eq 'Primary').id).ConnectionString}
    $return.AppConfigPriROConnStr = Retry-Command -ScriptBlock {(New-AzAppConfigurationStoreKey -ResourceGroupName $TargetResourceGroup -Name $AppConfig -ID ($IDCreds | Where-Object Name -eq 'Primary Read Only').id).ConnectionString}
    $return.AppConfigSecConnStr = Retry-Command -ScriptBlock {(New-AzAppConfigurationStoreKey -ResourceGroupName $TargetResourceGroup -Name $AppConfig -ID ($IDCreds | Where-Object Name -eq 'Secondary').id).ConnectionString}
    $return.AppConfigSecROConnStr = Retry-Command -ScriptBlock {(New-AzAppConfigurationStoreKey -ResourceGroupName $TargetResourceGroup -Name $AppConfig -ID ($IDCreds | Where-Object Name -eq 'Secondary Read Only').id).ConnectionString}
    return $return
}

function Update-CosmosKeys {        
    param(
        [Parameter(Mandatory=$true)]
        [string] $cosmosaccount,
        [string] $TargetResourceGroup
    )
    $return = @{}
    Write-Host "Regenerating keys for $cosmosaccount"
    #Regenerate keys
    $return.CosmosAccountPriKey = Retry-Command -ScriptBlock {(New-AzCosmosDBAccountKey -ResourceGroupName $TargetResourceGroup -Name $cosmosaccount -KeyKind primary)} -TimeoutInSecs 30
    $return.CosmosAccountPriROKey = Retry-Command -ScriptBlock {(New-AzCosmosDBAccountKey -ResourceGroupName $TargetResourceGroup -Name $cosmosaccount -KeyKind primaryReadonly)} -TimeoutInSecs 30
    $return.CosmosAccountSecKey = Retry-Command -ScriptBlock {(New-AzCosmosDBAccountKey -ResourceGroupName $TargetResourceGroup -Name $cosmosaccount -KeyKind secondary)} -TimeoutInSecs 30
    $return.CosmosAccountSecROKey = Retry-Command -ScriptBlock {(New-AzCosmosDBAccountKey -ResourceGroupName $TargetResourceGroup -Name $cosmosaccount -KeyKind secondaryReadonly)} -TimeoutInSecs 30
    #Obtain Connection Strings
    $return.CosmosAccountConnStr = Retry-Command -ScriptBlock {(Get-AzCosmosDBAccountKey -ResourceGroupName $TargetResourceGroup -Name $cosmosaccount -type "connectionstrings")}
    return $return
}

function Update-SignalRKeys {
    param(
        [Parameter(Mandatory=$true)]
        [string] $SignalRAccount,
        [string] $TargetResourceGroup
    )
    $return = @{}
    Write-Host "Regenerating keys for $SignalRAccount"
    #Regenerate keys
    Retry-Command -ScriptBlock {New-AzSignalRKey -ResourceGroupName $TargetResourceGroup -Name $SignalRAccount -KeyType Primary} -TimeoutInSecs 60
    Retry-Command -ScriptBlock {New-AzSignalRKey -ResourceGroupName $TargetResourceGroup -Name $SignalRAccount -KeyType Secondary} -TimeoutInSecs 60
    #Obtain Keys
    $return.SignalRKeys = Retry-Command -ScriptBlock {(Get-AzSignalRKey -ResourceGroupName $TargetResourceGroup -Name $SignalRAccount)}
    return $return
}
    
function Update-RedisCacheKeys {        
    param(
        [Parameter(Mandatory=$true)]
        [string] $redisCacheAccount,
        [string] $TargetResourceGroup
    )
    $return = @{}
    Write-Host "Regenerating keys for $redisCacheAccount"
    #Regenerate keys and obtain them
    $return.redisCacheKeyPri = Retry-Command -ScriptBlock {((New-AzRedisCacheKey -ResourceGroupName $TargetResourceGroup -Name $redisCacheAccount -KeyType Primary -Force).PrimaryKey)}
    $return.redisCacheKeySec = Retry-Command -ScriptBlock {((New-AzRedisCacheKey -ResourceGroupName $TargetResourceGroup -Name $redisCacheAccount -KeyType Secondary -Force).SecondaryKey)}
    return $return
}

function Update-AzureSearchServiceKeys{
    param(
        [Parameter(Mandatory=$true)]
        [string] $azureSearchService,
        [string] $TargetResourceGroup
    )
    $return = @{}
    Write-Host "Regenerating keys for $azureSearchService"
    #Regenerate keys and obtain them
    $return.azureSearchServiceKeyPri = Retry-Command -ScriptBlock {((New-AzSearchAdminKey -ResourceGroupName $TargetResourceGroup -ServiceName $azureSearchService -KeyKind Primary -Force).Primary)}
    $return.azureSearchServiceKeySec = Retry-Command -ScriptBlock {((New-AzSearchAdminKey -ResourceGroupName $TargetResourceGroup -ServiceName $azureSearchService -KeyKind Secondary -Force).Secondary)}
    return $return
}

function Update-SBNamespaceKeys {    
    param(
        [Parameter(Mandatory=$true)]
        [string] $SBNamespace,
        [string] $TargetResourceGroup
    )
    $return = @{}
    Write-Host "Regenerating keys for $SBNamespace"
    #Regenerate keys and obtain them
    $return.rootSBAccessPriKeys = Retry-Command -ScriptBlock {(New-AzServiceBusKey -ResourceGroup $TargetResourceGroup -Namespace $SBNamespace -Name RootManageSharedAccessKey -RegenerateKey PrimaryKey)}
    $return.rootSBAccessSecKeys = Retry-Command -ScriptBlock {(New-AzServiceBusKey -ResourceGroup $TargetResourceGroup -Namespace $SBNamespace -Name RootManageSharedAccessKey -RegenerateKey SecondaryKey)}
    $return.readWriteSBAccessPriKeys = Retry-Command -ScriptBlock {(New-AzServiceBusKey -ResourceGroup $TargetResourceGroup -Namespace $SBNamespace -Name ReadWrite -RegenerateKey PrimaryKey)}
    $return.readWriteSBAccessSecKeys = Retry-Command -ScriptBlock {(New-AzServiceBusKey -ResourceGroup $TargetResourceGroup -Namespace $SBNamespace -Name ReadWrite -RegenerateKey SecondaryKey)}
    $return.readSBAccessPriKeys = Retry-Command -ScriptBlock {(New-AzServiceBusKey -ResourceGroup $TargetResourceGroup -Namespace $SBNamespace -Name Read -RegenerateKey PrimaryKey)}
    $return.readSBAccessSecKeys = Retry-Command -ScriptBlock {(New-AzServiceBusKey -ResourceGroup $TargetResourceGroup -Namespace $SBNamespace -Name Read -RegenerateKey SecondaryKey)}
    return $return
}

function Update-EventHubNamespaceKeys {
    param(
        [Parameter(Mandatory=$true)]
        [string] $EventHubNamespace,
        [string] $SharedAccessPolicy,
        [string] $TargetResourceGroup
    )
    $return = @{}
    Write-Host "Regenerating keys for $EventHubNamespace Event Hub Namespace"
    #Regenerate keys and obtain them
    $return.EHNSAccessPriConnStr = Retry-Command -ScriptBlock {(New-AzEventHubKey -ResourceGroup $TargetResourceGroup -Namespace $EventHubNamespace -Name $SharedAccessPolicy -RegenerateKey PrimaryKey).PrimaryConnectionString}
    $return.EHNSAccessSecConnStr = Retry-Command -ScriptBlock {(New-AzEventHubKey -ResourceGroup $TargetResourceGroup -Namespace $EventHubNamespace -Name $SharedAccessPolicy -RegenerateKey SecondaryKey).SecondaryConnectionString}
    Return $return
}

function Update-EventHubInstanceKeys {
    param(
        [Parameter(Mandatory=$true)]
        [string] $EventHubNamespace,
        [string] $EventHub,
        [string] $SharedAccessPolicy,
        [string] $TargetResourceGroup
    )
    $return = @{}
    Write-Host "Regenerating keys for $EventHub Event Hub"
    #Regenerate keys and obtain them
    $return.EHAccessPriConnStr = Retry-Command -ScriptBlock {(New-AzEventHubKey -ResourceGroup $TargetResourceGroup -Namespace $EventHubNamespace -EventHub $EventHub -Name $SharedAccessPolicy -RegenerateKey PrimaryKey).PrimaryConnectionString}
    $return.EHAccessSecConnStr = Retry-Command -ScriptBlock {(New-AzEventHubKey -ResourceGroup $TargetResourceGroup -Namespace $EventHubNamespace -EventHub $EventHub -Name $SharedAccessPolicy -RegenerateKey SecondaryKey).SecondaryConnectionString}
Return $return
}
