plan "log helpers never fail the caller when the log target cannot be written"

bootstrap
source_libs

# A write to a closed descriptor fails; under set -e that used to abort the script
# (on device: BusyBox ash printf returns 1 when stdout is /dev/null).
_out=$( (set -e; SPECTER_LOG_FD=9; exec 9>&-; log_i "T" "info line"; log_w "T" "warn line"; echo survived) 2>/dev/null )
assert_eq "log_i/log_w: write failure is not fatal" "survived" "$_out"
_out=$( (set -e; exec 2>&-; log_e "T" "error line"; echo survived) )
assert_eq "log_e: write failure is not fatal" "survived" "$_out"
_out=$( (set -e; log_i "T" "visible") )
assert_eq "log_i: still writes normally" "visible" "$_out"

done_testing
