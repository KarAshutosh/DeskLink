#!/bin/bash
# @name     Desktop health
# @icon     gauge.with.dots.needle.33percent
# @about    Uptime, load, memory and home-disk usage on a remote desktop.
# @target   desktop
# @refresh  60
# @button   Top processes | run | ps -eo pid,pcpu,pmem,etime,comm --sort=-pcpu | head -12
# @button   Big folders in ~ | run | du -xsh ~/* ~/.[!.]* 2>/dev/null | sort -rh | head -10
# @button   Open top | terminal | top

echo "$(hostname -s)  up $(uptime -p 2>/dev/null | sed 's/^up //')"
echo "load $(cut -d' ' -f1-3 /proc/loadavg)  ($(nproc) CPUs)"
free -h | awk '/^Mem:/ {print "memory " $3 " used of " $2}'
df -h ~ | awk 'NR==2 {print "disk ~  " $3 " used of " $2 " (" $5 ")"; if ($5+0 >= 90) exit 2}'
