# Docker uses WSL 2 without a separate Linux distribution.
wsl.exe --install --no-distribution
if ($LASTEXITCODE -ne 0) { throw "WSL installation returned exit code $LASTEXITCODE." }
