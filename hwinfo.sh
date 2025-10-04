#!/bin/bash
# Hardware Info Script with RAID (perccli) Support
# Shows RAM, RAM modules, Disk drives, Disk count, and Total disk size.

WORKDIR="/tmp/perccli_install_$$"
PERC_URL="https://dl.dell.com/FOLDER07815522M/1/PERCCLI_7.1910.00_A12_Linux.tar.gz"
PERC_TARNAME=$(basename "$PERC_URL")

cleanup(){ rm -rf "$WORKDIR"; }
trap cleanup EXIT

echo "=== System Hardware Information ==="
echo

# ----------------- RAM -----------------
echo "Total RAM Size:"
free -h | awk '/Mem:/ {print $2}' | sed 's/i//'
echo

echo "RAM Modules:"
if command -v dmidecode >/dev/null 2>&1; then
  dmidecode -t memory | awk -F: '/Size:/{if($2 ~ /[0-9]/) {
      val=$2; gsub(/^[ \t]+|[ \t]+$/,"",val);
      if (val ~ /MB$/) {
          gsub(/ MB/,"",val); printf "%d GB\n", val/1024
      } else if (val ~ /GB$/) {
          gsub(/ GB/,"",val); printf "%d GB\n", val
      }
  }}'
  echo
  echo "Total RAM Modules Installed:"
  dmidecode -t memory | awk -F: '/Size:/{if($2 ~ /[0-9]/) count++} END{print count}'
else
  echo "dmidecode not installed."
fi
echo


# ----------------- RAID Detection -----------------
raid_info=$(lspci 2>/dev/null | grep -i -E "RAID|PERC|MegaRAID|Avago|Broadcom|LSI" || true)

install_perccli() {
  mkdir -p "$WORKDIR"
  cd "$WORKDIR" || return 1

  # Download tarball
  if command -v curl >/dev/null 2>&1; then
    curl -L -H "User-Agent: Mozilla/5.0" -o "$PERC_TARNAME" "$PERC_URL" || return 2
  else
    wget --header="User-Agent: Mozilla/5.0" -O "$PERC_TARNAME" "$PERC_URL" || return 2
  fi

  tar -xzf "$PERC_TARNAME" || return 3

  # Detect package type
  DEB=$(find . -name "*.deb" | head -1)
  RPM=$(find . -name "*.rpm" | head -1)

  if [ -n "$DEB" ]; then
    if command -v dpkg >/dev/null 2>&1; then
      dpkg -i "$DEB" || apt-get install -f -y
    else
      echo "[WARN] .deb package found but dpkg not available. Copying binary instead."
      cp perccli*64 /usr/local/bin/perccli64
      chmod +x /usr/local/bin/perccli64
    fi
  elif [ -n "$RPM" ]; then
    if command -v rpm >/dev/null 2>&1; then
      rpm -ivh "$RPM" || { command -v dnf >/dev/null 2>&1 && dnf install -y "$RPM"; } || \
                       { command -v yum >/dev/null 2>&1 && yum install -y "$RPM"; } || \
                       { command -v zypper >/dev/null 2>&1 && zypper install -y "$RPM"; }
    else
      echo "[WARN] .rpm package found but rpm not available. Copying binary instead."
      cp perccli*64 /usr/local/bin/perccli64
      chmod +x /usr/local/bin/perccli64
    fi
  else
    echo "[WARN] No .deb or .rpm found, copying binary manually."
    BIN=$(find . -type f -name "perccli*64" | head -1)
    if [ -n "$BIN" ]; then
      cp "$BIN" /usr/local/bin/perccli64
      chmod +x /usr/local/bin/perccli64
    else
      echo "[ERROR] perccli binary not found in archive."
      return 4
    fi
  fi

  return 0
}

FOUND_PERC=""
if [[ -n "$raid_info" ]]; then
  if command -v perccli64 >/dev/null 2>&1; then
    FOUND_PERC=$(command -v perccli64)
  elif [ -x "/opt/MegaRAID/perccli/perccli64" ]; then
    FOUND_PERC="/opt/MegaRAID/perccli/perccli64"
  fi

  if [ -z "$FOUND_PERC" ]; then
    install_perccli && FOUND_PERC="/opt/MegaRAID/perccli/perccli64"
  fi
fi

# ----------------- DISK INFO -----------------
if [ -n "$FOUND_PERC" ]; then
  echo "=== Disk Summary (RAID view) ==="
  RAID_OUTPUT=$($FOUND_PERC /c0 /eall /sall show 2>/dev/null | grep -E "^[0-9]+|^[0-9]+:[0-9]+")
  if [ -n "$RAID_OUTPUT" ]; then
    echo "$RAID_OUTPUT" | awk '{
      size=""; unit="";
      for (i=1; i<=NF; i++) {
        if ($i ~ /^[0-9.]+$/ && (i+1)<=NF && ($(i+1)=="GB" || $(i+1)=="TB")) {
          size=$i; unit=$(i+1);
        }
        else if ($i ~ /^[0-9.]+(GB|TB)$/) {
          val=$i;
          gsub(/GB|TB/,"",val);
          size=val;
          if ($i ~ /TB$/) unit="TB"; else unit="GB";
        }
      }
      if (size != "" && unit != "") {
        if (unit=="TB") { gbytes=size*1024 } else { gbytes=size }
        total+=gbytes;
        count++;
        # crude type detection by "SSD"/"HDD" keyword in line
        dtype="HDD"
        if (tolower($0) ~ /ssd/) {dtype="SSD"}
        if (dtype=="HDD") hdd++ ; else ssd++;
        printf "Drive: %-8s Size: %s %s Type: %s\n", $1, size, unit, dtype;
      }
    }
    END {
      printf "\nTotal Physical Disks: %d (HDDs: %d, SSDs: %d)\n", count, hdd, ssd;
      printf "Total Disk Size: %.2f GB\n", total;
    }'
  else
    echo "[INFO] No RAID drives found, falling back to Linux view."
    echo
    lsblk -d -o NAME,TYPE,SIZE,ROTA,MODEL | awk '
      $2=="disk" {
        dtype=($4==1?"HDD":"SSD")
        print "Drive:", $1, "Size:", $3, "Type:", dtype, "Model:", $5
        total++
        sum_bytes+=$3
        if(dtype=="HDD") hdd++; else ssd++
      }'
    echo
    lsblk -b -d -o TYPE,SIZE | awk -v hdd=0 -v ssd=0 '
      $1=="disk"{sum+=$2; count++}
      END {
        printf "Total Physical Disks: %d\n", count
        printf "Total Disk Size: %.2f GB\n", sum/1024/1024/1024
      }'
  fi
else
  echo "=== Disk Summary (Linux view) ==="
  lsblk -d -o NAME,TYPE,SIZE,ROTA,MODEL | awk '
    $2=="disk" {
      dtype=($4==1?"HDD":"SSD")
      print "Drive:", $1, "Size:", $3, "Type:", dtype, "Model:", $5
      count++
      sum_gb+=($3 ~ /T/? substr($3,1,length($3)-1)*1024 : substr($3,1,length($3)-1))
      if(dtype=="HDD") hdd++; else ssd++
    }
    END {
      printf "\nTotal Physical Disks: %d (HDDs: %d, SSDs: %d)\n", count, hdd, ssd
      printf "Total Disk Size: %.2f GB\n", sum_gb
    }'
fi

echo
echo "=== End of Report ==="
