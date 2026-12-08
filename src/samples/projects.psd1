# Devmenu project list.
# Host:   win = runs on Windows (pwsh), wsl = runs in WSL distro (bash, nvm loaded).
# Start:  one or more long-running/one-shot commands, each started headless in the project dir.
# Stop:   command run after the process tree is killed. Must never delete data
#         (no `docker compose down -v`, no `ddev delete`, no DB resets).
# Ports:  checked for the status light; first one is the main port.
# Docker: none | compose (docker compose ps in Dir) | ddev:<name> (ddev web container)
# Groups: start their members in order (waiting for each main port) and stop them in reverse.
@{
    Distro   = 'Ubuntu-24.04'
    Projects = @(
        @{
            Key = 'voorbeeld-app'; Label = 'Voorbeeld-app (Windows)'; Host = 'win'
            Dir = 'C:\Projects\voorbeeld-app'
            Desc = 'Voorbeeld: Vite-frontend met een database in docker compose. Pas aan via het potlood.'
            Start = @('npm run dev'); Stop = 'docker compose stop'
            Ports = @(5173); Docker = 'compose'
            Url = 'http://localhost:5173'
            Links = @{ 'Mailpit' = 'http://localhost:8025' }
        }
        @{
            Key = 'voorbeeld-ddev'; Label = 'Voorbeeld-site (WSL)'; Host = 'wsl'
            Dir = '/home/gebruiker/Projects/voorbeeld-site'
            Desc = 'Voorbeeld: Laravel-site in DDEV binnen WSL. Pas aan via het potlood.'
            Start = @('ddev start'); Stop = 'ddev stop'
            Ports = @(); Docker = 'ddev:voorbeeld-site'
            Url = 'https://voorbeeld-site.ddev.site'
            Links = @{}
        }
    )
    Groups   = @(
        @{ Key = 'stack'; Label = 'Hele stack'; Members = @('voorbeeld-app', 'voorbeeld-ddev') }
    )
}
