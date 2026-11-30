<#
.SYNOPSIS
Sets standard tags on a resource group required by DFE.

.DESCRIPTION
Ensures standard tags on a resource group exist, with a set value.

.PARAMETER ResourceGroupName
Name of the resource group to be created and \ or have tags applied

.PARAMETER Environment
Name of the environment, select from a valid ESFA environment name tag: Production, PreProduction, Dev or Test

.PARAMETER ParentBusiness
Name of the business to which the resources belong, select from either National Careers Service or National Careers Service (PP)

.PARAMETER Portfolio
The area of the business that the service resides in (ie: Funding and Allocations)

.PARAMETER ServiceLine
The sub-area of the business that the service resides in (ie: Funding)

.PARAMETER Service
The Service of the business. (ie: Funding and Allocations (ESFA))

.PARAMETER ServiceOffering
Name of the service offering to which the resources belong,  ie:  Calculate Funding Service (CFS)

.EXAMPLE
Set-ResourceGroupTags -ResourceGroupName "rg-t1dv-foobar-rg" 
    -Environment "Dev" 
    -ParentBusiness "Funding And Allocations" 
    -Portfolio "Education and Skills Funding Agency" 
    -ServiceLine "Funding"
    -ParentBusiness "Funding And Allocations" 
    -ServiceOffering "Calculate Funding Service (CFS)"
    -Service "Funding and Allocations (ESFA)"
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)]
    [string]$ResourceGroupName,
    [Parameter(Mandatory=$true)]
    [ValidateSet("Prod", "Pre-Prod", "Dev", "Test")]
    [string]$Environment,
    [Parameter(Mandatory=$true)]
    [string]$ParentBusiness,
    [Parameter(Mandatory=$true)]
    [string]$Portfolio,
    [Parameter(Mandatory=$true)]
    [string]$Service,
    [Parameter(Mandatory=$true)]
    [string]$ServiceLine,
    [Parameter(Mandatory=$true)]
    [string]$ServiceOffering
)

$Tags = @{
    Environment = $Environment
    'Parent Business' = $ParentBusiness
    Portfolio = $Portfolio
    Product = $ServiceOffering
    Service = $Service
    'Service Line' = $ServiceLine
    'Service Offering' = $ServiceOffering
}

Write-Verbose -Message "Attempting to retrieve existing resource group $ResourceGroupName"
$ResourceGroup = Get-AzResourceGroup -Name $ResourceGroupName -ErrorAction SilentlyContinue

if(!$ResourceGroup) {
    Write-Error -Message "Resource group $ResourceGroupName doesn't exist, exiting"
    exit 1
}

Write-Verbose -Message "Resource group $ResourceGroupName exists, validating tags"
$UpdateTags = $false

if ($ResourceGroup.Tags) {
    # Check existing tags and update if necessary
    $UpdatedTags = $ResourceGroup.Tags
    foreach ($Key in $Tags.Keys) {

        Write-Verbose "Current value of Resource Group Tag $Key is $($ResourceGroup.Tags[$Key])"
        if ($($ResourceGroup.Tags[$Key]) -eq $($Tags[$Key])) {
            Write-Verbose -Message "Current value of tag ($($ResourceGroup.Tags[$Key])) matches parameter ($($Tags[$Key]))"
        }
        elseif ($null -eq $($ResourceGroup.Tags[$Key])) {
            Write-Verbose -Message ("Tag value is not set, adding tag {0} with value {1}" -f $Key, $Tags[$Key])
            $UpdatedTags[$Key] = $Tags[$Key]
            $UpdateTags = $true
        }
        else {
            Write-Verbose -Message ("Tag value is incorrect, setting tag {0} with value {1}" -f $Key, $Tags[$Key])
            $UpdatedTags[$Key] = $Tags[$Key]
            $UpdateTags = $true
        }
    }
}
else {
    # No tags to check, just update with the passed in tags
    $UpdatedTags = $Tags
    $UpdateTags = $true
}

if ($UpdateTags) {
    Write-Host "Replacing existing tags:"
    $UpdatedTags
    Set-AzResourceGroup -Name $ResourceGroup.ResourceGroupName -Tag $UpdatedTags
}