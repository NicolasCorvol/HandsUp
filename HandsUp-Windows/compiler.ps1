# Compile HandsUp.exe dans ce dossier. Demande le SDK .NET 10.
# Les fichiers intermédiaires vont dans le dossier temporaire, hors de OneDrive.
$ErrorActionPreference = 'Stop'
dotnet publish "$PSScriptRoot\HandsUp.csproj" -c Release -o "$PSScriptRoot\build" --artifacts-path "$env:TEMP\handsup-build" -nologo -v quiet
if ($LASTEXITCODE -ne 0) { throw 'La compilation a échoué. Si HandsUp est ouvert, quittez-le puis recommencez.' }
$test = Start-Process "$PSScriptRoot\build\HandsUp.exe" '--self-test' -Wait -PassThru -NoNewWindow
if ($test.ExitCode -ne 0) { throw 'Le test automatique a échoué.' }
"Compilé : $PSScriptRoot\build\HandsUp.exe"
