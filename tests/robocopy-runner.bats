#!/usr/bin/env bats
# Robocopy runner with a stub powershell.exe. Native exit codes arrive with a 32 offset.

setup() {
    root=$(cd "$BATS_TEST_DIRNAME/.." && pwd)
    work=$(mktemp -d "${TMPDIR:-/tmp}/robocopy-bats.XXXXXXXX")
    cp "$root/backup/robocopy-runner/run_robocopy.sh" "$work/"
    mkdir "$work/bin"
    # Record the PowerShell command and return MOCK_STATUS (default: Robocopy exit 1).
    # shellcheck disable=SC2016
    printf '#!/bin/sh\nprintf "%%s\\n" "$4" >> "%s/commands"\nexit "${MOCK_STATUS:-33}"\n' "$work" > "$work/bin/powershell.exe"
    chmod +x "$work/bin/powershell.exe"
    export PATH="$work/bin:$PATH"
    cd "$work" || return 1
    printf 'robocopy.exe "A" "B" /L\r\nrobocopy.exe "C" "D" /L\r\n' > job.cmd
}

teardown() {
    cd "$BATS_TEST_DIRNAME" || return 1
    rm -rf -- "$work"
}

@test 'preview prints the job without running it' {
    run bash run_robocopy.sh --preview job.cmd
    [ "$status" -eq 0 ]
    [[ "$output" == *'Job preview only. No commands executed.'* ]]
    [[ "$output" == *'robocopy.exe "C" "D" /L'* ]]
    [ ! -e commands ]
}

@test 'accepts Robocopy exit codes below 8' {
    for code in 0 1 3 7; do
        MOCK_STATUS=$((32 + code)) run bash run_robocopy.sh job.cmd
        [ "$status" -eq 0 ]
        [[ "$output" == *"Robocopy completed ($code)"* ]]
    done
    [ "$(wc -l < commands)" -eq 8 ]
}

@test 'fails on Robocopy exit codes 8 and above' {
    for code in 8 16; do
        MOCK_STATUS=$((32 + code)) run bash run_robocopy.sh job.cmd
        [ "$status" -eq "$code" ]
        [[ "$output" == *"Robocopy failed ($code)"* ]]
    done
}

@test 'keeps PowerShell errors distinct from Robocopy codes' {
    MOCK_STATUS=1 run bash run_robocopy.sh job.cmd
    [ "$status" -eq 1 ]
    [[ "$output" == *'PowerShell failed (1)'* ]]
    [ "$(wc -l < commands)" -eq 1 ]
}

@test 'rejects lines that are not robocopy commands' {
    printf 'robocopy.exe "A" "B" /L\nRemove-Item C:\\Data -Recurse\n' > bad.cmd
    run bash run_robocopy.sh bad.cmd
    [ "$status" -eq 2 ]
    [[ "$output" == *'Invalid job line'* ]]
    [ "$(wc -l < commands)" -eq 1 ]
}

@test 'skips comments and blank lines but rejects an empty job' {
    printf '# nothing to do\r\n\r\n   \n' > empty.cmd
    run bash run_robocopy.sh empty.cmd
    [ "$status" -eq 2 ]
    [[ "$output" == *'Empty job'* ]]
    [ ! -e commands ]
}

@test 'escapes dollar signs in Windows paths' {
    printf 'robocopy.exe "C:\\Share$\\Docs" "D:\\Backup" /L\n' > dollar.cmd
    run bash run_robocopy.sh dollar.cmd
    [ "$status" -eq 0 ]
    grep -qF '"C:\Share`$\Docs"' commands
}

@test 'refuses to start a job that is already running' {
    exec 9>job.lock
    flock -n 9
    run bash run_robocopy.sh job.cmd
    exec 9>&-
    [ "$status" -eq 1 ]
    [[ "$output" == *'Job already running'* ]]
    [ ! -e commands ]
}

@test 'writes a log and calls the optional failure hook' {
    # shellcheck disable=SC2016
    printf '#!/bin/sh\nprintf "%%s|%%s|%%s\\n" "$1" "$2" "$3" > hook\n' > SendEmail.sh
    chmod +x SendEmail.sh
    MOCK_STATUS=40 run bash run_robocopy.sh job.cmd
    [ "$status" -eq 8 ]
    grep -q 'Robocopy failed (8)' job.log
    [ "$(cat hook)" = "job|Robocopy failed (8)|$work/job.log" ]
}

@test 'prints usage for a missing job file' {
    run bash run_robocopy.sh missing.cmd
    [ "$status" -eq 2 ]
    [[ "$output" == *'Usage:'* ]]
}
