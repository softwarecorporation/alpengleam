# shellcheck shell=sh
# Read once by the interactive desktop shell, not by its child processes.
unset ENV
export ALPENGLEAM_DESKTOP=1
printf '\033[1mAlpengleam\033[0m  Desktop\n\n'
printf 'Start Steam:  alpengleam steam\nCheck setup:  alpengleam --check steam\n\n'
PS1='alpengleam:\w $ '
