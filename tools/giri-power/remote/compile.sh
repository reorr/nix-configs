#!/run/current-system/sw/bin/bash
export PATH=/run/wrappers/bin:/etc/profiles/per-user/imo/bin:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin
# 1-core gcc compile loop background workload. Run as imo.
source "$(dirname "$0")/common.sh"
cmd=${1:?start|stop}
case "$cmd" in
  start)
    if [ ! -f /tmp/giri-power-bench.c ]; then
      cat > /tmp/giri-power-bench.c <<'C'
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
static double f(double x){ return sin(x)*cos(x)+sqrt(fabs(x))+exp(-x*x); }
int main(int argc,char**argv){ double s=0; for(int i=0;i<200000;i++) s+=f((double)i/100.0)+strlen(argv[0]); printf("%f\n",s); return 0; }
C
    fi
    nohup setsid /run/current-system/sw/bin/timeout 100000 /run/current-system/sw/bin/sh -c 'while :; do gcc -O2 -pipe -c /tmp/giri-power-bench.c -o /tmp/giri-power-bench.o 2>/dev/null; done' >/dev/null 2>&1 </dev/null &
    echo $! > /tmp/giri-power-compile.pid
    echo "compile_started pid=$(cat /tmp/giri-power-compile.pid)"
    ;;
  stop)
    if [ -f /tmp/giri-power-compile.pid ]; then
      kill -TERM -"$(cat /tmp/giri-power-compile.pid)" 2>/dev/null || true
      rm -f /tmp/giri-power-compile.pid
    fi
    echo "compile_stopped"
    ;;
  *) echo "unknown compile command" >&2; exit 2;;
esac
