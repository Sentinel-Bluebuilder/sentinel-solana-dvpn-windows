#!/bin/bash
# Installs one Windows evaluation version in a KVM machine and waits for its two reports (after setup, after a restart).
set -u
v=$1; mkdir -p out "$PWD/disk" "$PWD/shared"; start=$(date +%s); took() { echo $(( ($(date +%s) - start) / 60 )); }
[ -c /dev/kvm ] || { echo 'NO   /dev/kvm is missing'; exit 1; }
echo 'YES  /dev/kvm'; sudo chmod 666 /dev/kvm
sudo docker run -d --name win -e VERSION="$v" -e RAM_SIZE=8G -e CPU_CORES=4 -e DISK_SIZE=48G --device=/dev/kvm --device=/dev/net/tun --cap-add NET_ADMIN \
  -v "$PWD/disk:/storage" -v "$PWD/shared:/shared" -v "$PWD/tests/live/trial/oem:/oem" -p 127.0.0.1:8006:8006 --stop-timeout 60 dockurr/windows:6.06 >/dev/null || exit 1
seen=''
for i in $(seq 200); do
  for s in install restarted; do
    [ -s "shared/$s.json" ] && [[ $seen != *$s* ]] && { seen="$seen $s"; echo "YES  report '$s' after $(took) min"; cat "shared/$s.json"; }
  done
  [[ $seen == *restarted* ]] && break
  [ "$(sudo docker inspect -f '{{.State.Running}}' win)" = true ] || { echo 'NO   the machine stopped'; break; }
  [ $((i % 10)) = 0 ] && { echo "... $(took) min, disk $(sudo du -sh disk | cut -f1), free $(df -h --output=avail . | tail -1)"; sudo docker logs win 2>&1 | tail -2 | cut -c1-200; }
  sleep 30
done
sudo docker logs win > out/vm.log 2>&1; cp shared/*.json out/ 2>/dev/null
grep -i -E 'download|https?://' out/vm.log | cut -c1-200 | head -8
sudo du -sh disk
[[ $seen == *restarted* ]] || { echo "NO   no report after $(took) min"; exit 1; }
