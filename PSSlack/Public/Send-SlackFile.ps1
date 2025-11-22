function Send-SlackFile {
    <#
    .SYNOPSIS
        Send a Slack file

    .DESCRIPTION
        Send a Slack file

    .PARAMETER Token
        Token to use for the Slack API

        Default value is the value set by Set-PSSlackConfig

    .PARAMETER Content
        Content of the file to send.  Text is editable after sending.

    .Parameter FileType
        If specified, override the FileType determined by the filename.

        List of types: https://api.slack.com/types/file#file_types

    .PARAMETER Channel
        Optional channel, private group, or IM channel to send file to. Can be an encoded ID, or a name.

    .PARAMETER Thread
        Optional thread where file is sent. Needs to be the parent thread id which is either the ts or thread_ts.

        Can find a ts by querying https://api.slack.com/methods/conversations.history

    .PARAMETER FileName
        Required filename for this file.  Used to determine syntax highlighting and other functionality.

    .PARAMETER Title
        Optional title of the file

    .PARAMETER Comment
        Optional initial comment for the file

    .PARAMETER ForceVerbose
        If specified, don't explicitly remove verbose output from Invoke-RestMethod

        *** WARNING ***
        This will expose your token in verbose output

    .EXAMPLE
        Send-SlackFile -Token $Token `
                       -Channel general `
                       -Content 'get-help about_* | get-random' `
                       -FileType perl `
                       -filename example.ps1

        # Send a slack file that turns into a snippet.
        # Use perl, because PowerShell syntax highlighting is sad

    .EXAMPLE
        Send-SlackFile -Channel '@wframe' `
                       -path C:\homer.gif `
                       -title homer

        # Send a gif to @wframe using a previously-stored token (Set-PSSlackConfig)

    .FUNCTIONALITY
        Slack

    .LINK
        https://api.slack.com/methods/files.getUploadURLExternal

    .LINK
        https://api.slack.com/methods/files.completeUploadExternal
    #>

    [cmdletbinding(DefaultParameterSetName = 'Content')]
    param (
        [string]$Token = $Script:PSSlack.Token,

        [parameter(ParameterSetName = 'Content',
                   Mandatory = $True)]
        [string]$Content,

        [validatescript({Test-Path -PathType Leaf -Path $_})]
        [parameter(ParameterSetName = 'File',
                   Mandatory = $True)]
        [string]$Path,

        [parameter(ParameterSetName = 'Content')]
        [string]$FileType,

        [string[]]$Channel,
        [string]$Thread,
        [string]$FileName,
        [String]$Title,
        [String]$Comment,

        [switch]$ForceVerbose = $Script:PSSlack.ForceVerbose
    )
    process
    {
        Write-Verbose "$($PSBoundParameters | Remove-SensitiveData | Out-String)"
        if(-not $Token) {
            throw 'Please supply a Slack Api Token with Set-SlackApiToken.'
        }
        $secureToken = ConvertTo-SecureString -String $Token -AsPlainText -Force

        # File name and length
        if($Content) {
            $contentBytes = [System.Text.Encoding]::UTF8.GetBytes($Content)
            $fileLength = $contentBytes.Length
        }
        else {
            if([string]::IsNullOrWhiteSpace($FileName)) {
                $FileName = Split-Path -Path $Path -Leaf
            }
            $fileLength = (Get-Item -Path $Path).Length
        }

        # Step 1: Get upload URL
        $uploadRequest = @{
            filename = $FileName
            length   = $fileLength
        }
        # Potential future enhancement: alt_text support
        # if($AltText) {
        #     $uploadRequest['alt_text'] = $AltText
        # }
        if($FileType) {
            $uploadRequest['snippet_type'] = $FileType
        }
        $getUrlParams = @{
            Body           = $uploadRequest
            ContentType    = 'application/x-www-form-urlencoded'
            Method         = 'POST'
            Uri            = 'https://slack.com/api/files.getUploadURLExternal'
            Verbose        = $ForceVerbose.IsPresent
        }
        if($IsCoreCLR) {
            $getUrlParams['Authentication']  = 'Bearer'
            $getUrlParams['Token'] = $secureToken
        }
        else {
            $getUrlParams['Headers'] = @{ Authorization = "Bearer $Token" }
        }
        $uploadUrlResponse = Invoke-RestMethod @getUrlParams
        if($null -ne $uploadUrlResponse -and $false -eq $uploadUrlResponse.ok) {
            $uploadUrlResponse | Parse-SlackError
        }
        else {
            # Step 2: Upload content or file to the provided URL
            $uploadParams = @{
                ContentType    = 'application/octet-stream'
                Method         = 'POST'
                Uri            = $uploadUrlResponse.upload_url
                Verbose        = $ForceVerbose.IsPresent
            }
            if($Content) {
                $uploadParams['Body'] = $contentBytes
            }
            else {
                $uploadParams['InFile'] = $Path
            }
            # The upload_url is pre-signed, so no auth token is needed
            $uploadResponse = Invoke-RestMethod @uploadParams
            if($null -ne $uploadResponse -and $false -eq $uploadResponse.ok) {
                $uploadResponse | Parse-SlackError
            }

            # Step 3: Complete the upload
            $completeRequest = @{
                files = @(
                    @{
                        id = $uploadUrlResponse.file_id
                    }
                )
            }
            if($Comment) {
                $completeRequest['initial_comment'] = $Comment
                # Potential future enhancement: add support for custom message blocks
            }
            if($Title) {
                $completeRequest.files[0]['title'] = $Title
            }
            if($Thread) {
                # thread_ts requires a single channel_id when completing upload in a thread
                if($Channel) {
                    $completeRequest['channel_id'] = $Channel | Where-Object { $_ } | Select-Object -First 1
                }
                $completeRequest['thread_ts'] = $Thread
            }
            else {
                # If not targeting a thread, multiple channels can be specified
                if($Channel) {
                    $completeRequest['channels'] = ($Channel | Where-Object { $_ } | Select-Object -Unique) -join ','
                }
            }
            $completeParams = @{
                Body           = $completeRequest | ConvertTo-Json -Depth 10
                ContentType    = 'application/json; charset=utf-8'
                Method         = 'POST'
                Uri            = 'https://slack.com/api/files.completeUploadExternal'
                Verbose        = $ForceVerbose.IsPresent
            }
            if($IsCoreCLR) {
                $completeParams['Authentication']  = 'Bearer'
                $completeParams['Token'] = $secureToken
            }
            else {
                $completeParams['Headers'] = @{ Authorization = "Bearer $Token" }
            }
            $response = Invoke-RestMethod @completeParams
            if($null -ne $response -and $false -eq $response.ok) {
                $response | Parse-SlackError
            }
            $response
        }
    }
}
