<#
.SYNOPSIS
Audit the RUs of cosmos collections, and alert if unexpected issues are found

.DESCRIPTION
Audit the RUs of cosmos collections, and alert if unexpected issues are found

.PARAMETER Path
Path to the json file describing the environment

.PARAMETER ResourceGroupName
The name of the resource group containing the cosmos accounts

.EXAMPLE
Invoke-CosmosCollectionRequestUnitCheck -Path someFile.json -ResourceGroupName "rg-t1dv-foobar-rg" 
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)]
    [string] $Path,
    [Parameter(Mandatory=$true)]
    [string] $ResourceGroupName,
    [Parameter(Mandatory=$true)]
    [string] $SlackToken
)


function Get-JsonFile {
    param(
        [Parameter(Mandatory=$true)]
        [string] $Path
    )

    $content = Get-Content -Path $Path -Raw

    $convertedObject = $content | ConvertFrom-Json 

    return $convertedObject
}

function Convert-ArrayToSlackList
{
    param(
        [string[]] $InputString
    )

    return (($InputString | ForEach-Object { " - $_" }) -join "`n")
}

function Get-CollectionsFromCosmos {
    param(
        [Parameter(Mandatory=$true)]
        [string] $AccountName,
        [Parameter(Mandatory=$true)]
        [string] $AccountType,
        [Parameter(Mandatory=$true)]
        [string] $ResourceGroup,
        [Parameter(Mandatory=$true)]
        [string] $Database
    )

    Write-Verbose "Querying collections on cosmos account '$AccountName' in database '$Database'."


    $queryObject = "container"

    if ($AccountType -ieq "gremlin") {
        $queryObject = "graph"
    }

    $cmd = "az cosmosdb $AccountType $queryObject list --account-name $AccountName --resource-group $ResourceGroup --database-name $Database"

    $results = Invoke-Expression -Command $cmd -OutVariable $results
    $resultsObj = $results | ConvertFrom-Json

    Write-Verbose "Returning $($resultsObj.Count) collections.."

    return $resultsObj
}

function Get-CollectionThroughputFromCosmos {
    param(
        [Parameter(Mandatory=$true)]
        [string] $AccountName,
        [Parameter(Mandatory=$true)]
        [string] $AccountType,
        [Parameter(Mandatory=$true)]
        [string] $ResourceGroup,
        [Parameter(Mandatory=$true)]
        [string] $Database,
        [Parameter(Mandatory=$true)]
        [string] $Collection
    )

    Write-Verbose "Querying throughput for collection '$Collection' on cosmos account '$AccountName' in database '$Database'."

    $queryObject = "container"

    if ($AccountType -ieq "gremlin") {
        $queryObject = "graph"
    }

    $cmd = "az cosmosdb $AccountType $queryObject throughput show --account-name $AccountName --resource-group $ResourceGroup --database-name $Database --name $Collection"

    $results = Invoke-Expression -Command $cmd -OutVariable $results

    $resultsObj = $results | ConvertFrom-Json

    return $resultsObj
}


$jsonObject = Get-JsonFile -Path $Path

$errors = @()

foreach($account in $jsonObject.accounts) {
    Write-Verbose "Checking cosmos account $($account.Name)"

    foreach($database in $account.databases) {
        Write-Verbose "Checking database $($database.name) on cosmos account $($account.Name)"
        $collectionsOnAccount = Get-CollectionsFromCosmos -AccountName $account.Name -AccountType $account.type -ResourceGroup $ResourceGroupName -Database $database.name
        $collectionNamesOnAccount = $collectionsOnAccount | Select-Object -ExpandProperty name
        $collectionNamesInConfig = $database.collections | Select-Object -ExpandProperty name

        Write-Verbose "Seeing if we have any collections on the cosmos account that aren't in the configuration file"
        $collectionsNotInConfig =  $collectionNamesInConfig | Where-Object {$_ -notin $collectionNamesOnAccount }

        foreach($collection in $collectionsNotInConfig) {
            $errors += @{
                Account = $account.name
                Database = $database.name
                Collection = $collection
                ErrorType = "NotFoundInConfig"
            }
        }

        Write-Verbose "Seeing if we have any collections that are in the configuration but not on the cosmos account"
        $collectionsNotOnAccount = $collectionNamesOnAccount | Where-Object {$_ -notin $collectionNamesInConfig }

        foreach($collection in $collectionsNotOnAccount) {
            $errors += @{
                Account = $account.name
                Database = $database.name
                Collection = $collection
                ErrorType = "NotFoundOnAccount"
            }
        }


        $collectionsToIterateOver = $collectionNamesInConfig | Where-Object { $_ -in $collectionNamesOnAccount }

        Write-Verbose "Iterating over $($collectionsToIterateOver.Count) collections that exist in both the configuration file and on the account..."

        foreach($collection in $collectionsToIterateOver) {
            $configurationCollection = $database.collections | Where-Object { $_.name -eq $collection }

            $actualThroughput = Get-CollectionThroughputFromCosmos -AccountName $account.Name -AccountType $account.type -ResourceGroup $ResourceGroupName -Database $database.name -Collection $collection

            if($actualThroughput.resource.throughput -gt $configurationCollection.expectedThroughput) {
                $errors += @{
                    Account = $account.name
                    Database = $database.name
                    Collection = $collection
                    ErrorType = "ThroughputExceeded"
                    ExpectedThroughput = $configurationCollection.expectedThroughput
                    ActualThroughput = $actualThroughput.resource.throughput
                }
            }
        }
    }
}


Write-Verbose "After audit, I've found $($errors.Count) issues."

# Conditionally send messages to slack.
if($errors.Count -eq 0) {
    Write-Verbose "Skipping sending message to slack"
}
else
{
    $slackMessage = "The following issues were found when looking for over-provisioned collections:"
    $slackMessage += $errors

    $notInConfigErrors = $errors | Where-Object { $_.ErrorType -eq "NotFoundInConfig" } | ForEach-Object { "Account Name: $($_.Account), Database: $($_.Database), Collection: $($_.Collection)"}
    $notOnAccountErrors = $errors | Where-Object { $_.ErrorType -eq "NotFoundOnAccount" } | ForEach-Object { "Account Name: $($_.Account), Database: $($_.Database), Collection: $($_.Collection)"}
    $throughputErrors = $errors | Where-Object { $_.ErrorType -eq "ThroughputExceeded" } | ForEach-Object { "Account Name: $($_.Account), Database: $($_.Database), Collection: $($_.Collection) (actual throughput $($_.ActualThroughput) was higher than expected $($_.ExpectedThroughput))"}

    $messageBody = @{
        channel = "#cfs-alerts"
        attachments = @(
        )
    }

    if($notInConfigErrors.Count -gt 0) {
        $messageBody.attachments += @{
            color = "#ff0000"
            title = "Collections missing in the configuration file"
            mrkdwn_in = "text"
            text = Convert-ArrayToSlackList -InputString $notInConfigErrors
        }
    }

    if($notOnAccountErrors.Count -gt 0) {
        $messageBody.attachments += @{
            color = "#ff0000"
            title = "Collections missing on the cosmos db account"
            mrkdwn_in = "text"
            text = Convert-ArrayToSlackList -InputString $notOnAccountErrors
        }
    }

    if($throughputErrors.Count -gt 0) {
        $messageBody.attachments += @{
            color = "#ff0000"
            title = "Collections that exceed expected throughput"
            mrkdwn_in = "text"
            text = Convert-ArrayToSlackList -InputString $throughputErrors
        }
    }

    $serializedMessage = "payload=$($messageBody | ConvertTo-Json -Depth 5)"

    Write-Verbose "Payload:"
    Write-Verbose $serializedMessage
    Write-Verbose "End of payload"

    Write-Verbose "Sending message to slack...."
    Invoke-RestMethod -Uri "https://hooks.slack.com/services/$($SlackToken)" -Method POST -UseBasicParsing -Body $serializedMessage
    Write-Verbose "Done...."
}