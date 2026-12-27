################################
# Helpers for use within tests #
################################

# FUNCTION: _zunit_quote_words [[[
# Quote words for eval into $reply, leaving shell syntax bare
function _zunit_quote_words() {
    local -a bare
    bare=(
        # Allow redirections and running multiple commands
        "[[:digit:]]#(>|>>)(&|)[[:digit:]]#"
        "[[:digit:]]#(<|<<)(&|)[[:digit:]]#"
        "<<<" ";" "\\|" "\\|\\|" "&" "&&"

        # an array assignment spread over words, var=( ... )
        "([0-9]##|[a-zA-Z_][a-zA-Z0-9_]#)=(\\(|)" "\\)"
    )

    local word head
    reply=()
    for word in "$@"; do
        head=''
        if [[ $word != (${(j:|:)~bare}) ]]; then
            # quote only the value, or the assignment stops being one
            if [[ $word == (#b)(([0-9]##|[a-zA-Z_][a-zA-Z0-9_]#)=)(*) ]]; then
                head=$match[1] word=$match[3]
            fi
            word="\"${word//(#b)([\"\`\\\$])/\\${match[1]}}\""
        fi
        reply+=("$head$word")
    done
} # ]]]
# FUNCTION: assert [[[
# Redirect the assertion shorthand to the correct function
function assert() {
    local value=$1 assertion=$2
    local -a comparisons

    # Preserve current $IFS
    local oldIFS=$IFS
    IFS=$'\n'

    # Store all comparison values in an array
    comparisons=(${(@)@:3})

    # If no assertion is passed, then use the first value, as it
    # could be that the value is simply empty
    if [[ -z $assertion ]]; then
        assertion=$value
        value=""
    fi

    # Check that the requested assertion method exists
    if (( ! $+functions[_zunit_assert_${assertion}] )); then
        echo "$(color red "Assertion $assertion does not exist")"
        exit 127
    fi

    # Increment the assertion count
    _zunit_assertion_count=$(( _zunit_assertion_count + 1 ))

    # Run the assertion
    "_zunit_assert_${assertion}" "$value" ${(@f)comparisons[@]}

    local state=$?

    # If the assertion failed, then return that exit code to the
    # test, which will stop its execution and mark it as failed
    if [[ $state -ne 0 ]]; then
        exit $state
    fi

    # Reset $IFS
    IFS=$oldIFS
} # ]]]
# FUNCTION: color [[[
# Colorise and style a string
function color() {
    local color=$1 style=$2 b=0

    shift

    case $style in
        bold|b)           b=1; shift ;;
        italic|i)         b=2; shift ;;
        underline|u)      b=4; shift ;;
        inverse|in)       b=7; shift ;;
        strikethrough|s)  b=9; shift ;;
    esac

    case $color in
        black|b)    echo "\033[${b};30m${@}\033[0;m" ;;
        red|r)      echo "\033[${b};31m${@}\033[0;m" ;;
        green|g)    echo "\033[${b};32m${@}\033[0;m" ;;
        yellow|y)   echo "\033[${b};33m${@}\033[0;m" ;;
        blue|bl)    echo "\033[${b};34m${@}\033[0;m" ;;
        magenta|m)  echo "\033[${b};35m${@}\033[0;m" ;;
        cyan|c)     echo "\033[${b};36m${@}\033[0;m" ;;
        white|w)    echo "\033[${b};37m${@}\033[0;m" ;;
        *)          echo "\033[${b};38;5;$(( ${color} ))m${@}\033[0;m" ;;
    esac
} # ]]]
# FUNCTION: error [[[
# Mark the current test as skipped
function error() {
    # Exit code 78 will end the test, and report an error. The error message
    # is echoed to stdout first, so that it can be picked up by the error handler
    echo "$@"
    exit 78
} # ]]]
# FUNCTION: evl [[[
# Eval given code and capture its output and exit status
function evl() {
    # Separation of the main zunit option scope
    setopt localoptions

    # Within tests, the shell is set to exit immediately when errors
    # occur. Since we want to capture the exit code of the command
    # we're running, we stop the shell from exiting on error temporarily
    unsetopt ERR_EXIT

    # Preserve current $IFS
    local ___oldIFS=$IFS ___name
    local -a ___cmd

    # Store each word of the command in an array, and grab the first
    # argument which is the command ___name
    ___cmd=("${@[@]}")
    ___name="${___cmd[1]}"

    # If the command is not an existing command or file,
    # then prepend the test directory to the path
    type -- $___name > /dev/null
    if [[ $? -ne 0 && ! -f $___name && -f "$testdir/${___name}" ]]; then
        ___cmd[1]="$testdir/${___name}"
    fi

    () {
        local -a reply
        _zunit_quote_words "$@"
        ___cmd=("${reply[@]}")
    } "${___cmd[@]}"

    # Prepare the output file
    local ___OUTFILE=$(mktemp)

    # The new line is important, it makes the error messages include the line
    # number, i.e. e.g.:
    #   eval:1: command not found: a-non-existent-command
    # It would be skipped otherwise, i.e. "eval: command ..." would be printed.
    # This is to maintain consistency with the messages printed from run().
    IFS=$'\n' builtin eval "function __eval {
        ${___cmd[@]} \
        }; __eval >!$___OUTFILE 2>&1";

    # Get the process exit state
    state="$?"

    # $(<...) trims all trailing \n-s, therefore cat is being used
    output="$(cat "$___OUTFILE")"

    # Cleanup
    unset -f __eval;
    command rm -f "$___OUTFILE"

    # Store individual lines of output in an array
    IFS=$'\n'
    lines=("${(@f)output}")

    # Restore $IFS
    IFS=$___oldIFS

    # Print the command output if --verbose is specified
    if [[ -n $verbose && -n $output ]]; then
        echo $output
    fi
} # ]]]
# FUNCTION: fail [[[
# Mark the current test as failed
function fail() {
    # Any non-zero exit code without special meaning will mark the test as failed.
    # The failure message is echoed to stdout first, so that it can be picked up
    # by the error handler
    echo "$@"
    exit 1
} # ]]]
# FUNCTION: load [[[
# Find a file, and load it into the environment
function load() {
    local name="$1"
    local filename

    # If filepath is absolute, then use it as is
    if [[ "${name:0:1}" = "/" ]]; then
        filename="${name}"
        # If it's relative, prepend the test directory
    else
        filename="$testdir/${name}"
    fi

    # Check if the file exists
    if [[ -f "$filename" ]]; then
        # Source the file and exit if it's found
        source "$filename"
        return 0
    fi

    # Perform the check again, adding the .zsh extension
    if [[ -f "$filename.zsh" ]]; then
        # Source the file and exit if it's found
        source "$filename.zsh"
        return 0
    fi

    # We couldn't find the file, so output an error message to the user
    # and fail the test
    echo "File $filename does not exist" >&2
    exit 1
} # ]]]
# FUNCTION: pass [[[
# Mark the current test as passed
function pass() {
    # Exit code 0 will end the test, and mark is as passed. The reason for
    # skipping is echoed to stdout first, so that it can be picked up by the
    # error handler
    exit 0
} # ]]]
# FUNCTION: run [[[
# Run an external command and capture its output and exit status
function run() {
    # Within tests, the shell is set to exit immediately when errors
    # occur. Since we want to capture the exit code of the command
    # we're running, we stop the shell from exiting on error temporarily
    unsetopt ERR_EXIT

    # Preserve current $IFS
    local oldIFS=$IFS name
    local -a cmd

    # Store each word of the command in an array, and grab the first
    # argument which is the command name
    cmd=("${@[@]}")
    name="${cmd[1]}"

    # If the command is not an existing command or file,
    # then prepend the test directory to the path
    type -- $name > /dev/null
    if [[ $? -ne 0 && ! -f $name && -f "$testdir/${name}" ]]; then
        cmd[1]="$testdir/${name}"
    fi

    () {
        local -a reply
        _zunit_quote_words "$@"
        cmd=("${reply[@]}")
    } "${cmd[@]}"

    # The new line is important, it makes the error messages include the line
    # number, i.e. e.g.:
    #   run:1: command not found: a-non-existent-command
    # It would be skipped otherwise, i.e. "run: command ..." would be printed
    IFS=$'\n' eval "output=\$( function run {
    ${cmd[@]} 2>&1 }; run )";

    # Get the process exit state
    state="$?"

    # Store individual lines of output in an array
    IFS=$'\n'
    lines=("${(@f)output}")

    # Restore $IFS
    IFS=$oldIFS

    # Print the command output if --verbose is specified
    if [[ -n $verbose && -n $output ]]; then
        echo $output
    fi

    # Restore the exit on error state
    setopt ERR_EXIT
} # ]]]
# FUNCTION: skip [[[
# Mark the current test as skipped
function skip() {
    # Exit code 48 will skip the test, so all we have to do
    # to mark the test as skipped is exit.
    # The reason for skipping is echoed to stdout first, so that
    # it can be picked up by the error handler
    echo "$@"
    exit 48
} # ]]]

# vim: ft=zsh sw=4 ts=4 et foldmarker=[[[,]]] foldmethod=marker
