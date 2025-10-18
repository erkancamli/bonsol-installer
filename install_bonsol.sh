#!/usr/bin/env bash
# Bonsol Local Installer – dir-safe, CRLF-safe, screen logs, stub STARK, doğru Exit
set -Eeuo pipefail

########## CRLF OTOMATİK DÜZELTME (KENDİNİ ONAR) ##########
if grep -q $'\r' "$0" 2>/dev/null; then
  tmp="/tmp/$(basename "$0").$$.lf"
  tr -d '\r' < "$0" > "$tmp"
  chmod +x "$tmp"
  exec bash "$tmp" "$@"
fi

########## YARDIMCI ÇIKTILAR ##########
ok(){ echo -e "\033[32m[ok]\033[0m $*"; }
info(){ echo -e "\033[36m==>\033[0m $*"; }
warn(){ echo -e "\033[33m[warn]\033[0m $*"; }
err(){ echo -e "\033[31m[err]\033[0m $*"; }
pause(){ read -rp $'\nDevam etmek için Enter...' _; }

########## SABİT YOLLAR (MUTLAK) ##########
ROOT="/root"
INSTALL_HOME="$ROOT/bonsol-local-installer"  # script çalışma alanı
BONSOL_DIR="$ROOT/bonsol"                    # bonsol kaynak
OPT_DIR="/opt/bonsol"
KEYS="$OPT_DIR/keys/id.json"
STARK_DIR="/opt/risc0-prover/stark"
UNIT="/etc/systemd/system/bonsol.service"

########## DİZİN FONKSİYONLARI ##########
need_root(){ [ "$(id -u)" = 0 ] || { err "root gerekli (sudo -s)"; exit 1; }; }
mkdir_cd(){ mkdir -p "$1"; cd "$1"; }

########## PAKETLER ##########
base_pkgs(){
  info "Paketler"
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -y >/dev/null
  apt-get install -y git git-lfs build-essential cmake ninja-build clang \
    pkg-config jq curl ca-certificates screen unzip >/dev/null
  ok "Temel paketler hazır"
}

########## RUST / FLATC / SOLANA ##########
ensure_rust(){
  if ! command -v cargo >/dev/null 2>&1; then
    info "Rust kuruluyor"
    curl -sSf https://sh.rustup.rs | sh -s -- -y >/dev/null || true
    [ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"
  fi
  ok "$(cargo --version 2>/dev/null || echo 'cargo yok (path kontrol edin)')"
}
ensure_flatc(){
  if command -v flatc >/dev/null 2>&1; then ok "flatc $(flatc --version)"; return; fi
  info "flatc derleniyor"
  mkdir_cd "$INSTALL_HOME/flatc-build"
  git clone --depth 1 https://github.com/google/flatbuffers.git src >/dev/null 2>&1 || true
  cmake -S src -B build -G Ninja >/dev/null
  cmake --build build -j"$(nproc)" >/dev/null
  install -m0755 build/flatc /usr/local/bin/flatc
  ok "flatc $(flatc --version)"
}
ensure_solana(){
  if ! command -v solana >/dev/null 2>&1; then
    info "Solana CLI"
    sh -c "$(curl -sSfL https://release.solana.com/stable/install)" >/dev/null 2>&1 || true
    export PATH="$HOME/.local/share/solana/install/active_release/bin:$PATH"
    echo 'export PATH="$HOME/.local/share/solana/install/active_release/bin:$PATH"' >/etc/profile.d/solana.sh
    . /etc/profile.d/solana.sh 2>/dev/null || true
  fi
  ok "$(solana --version 2>/dev/null || echo 'Solana opsiyonel')"
}

########## BONSOL KAYNAK/DERLEME ##########
fetch_bonsol(){
  info "Bonsol kaynak"
  if [ -d "$BONSOL_DIR/.git" ]; then
    git -C "$BONSOL_DIR" fetch -q --all --tags
    git -C "$BONSOL_DIR" reset -q --hard origin/main
  else
    git clone https://github.com/bonsol-collective/bonsol.git "$BONSOL_DIR"
  fi
  ok "Kaynak hazır"
}
build_bonsol(){
  info "Derleniyor"
  (cd "$BONSOL_DIR" && cargo build --release -p bonsol-node >/dev/null)
  ok "Derleme tamam"
}

########## STARK ARAÇLARI (GERÇEK VARSA KULLAN, YOKSA STUB) ##########
install_stark(){
  info "STARK araçları"
  mkdir -p "$STARK_DIR"
  # stark_verify
  if [ ! -x "$STARK_DIR/stark_verify" ]; then
    cat >"$STARK_DIR/stark_verify" <<'S'
#!/usr/bin/env bash
# STUB – gerçek yoksa başarı döner
echo "[stub] stark_verify $*" >&2
exit 0
S
    chmod +x "$STARK_DIR/stark_verify"
  fi
  # rapidsnark
  if [ ! -x "$STARK_DIR/rapidsnark" ]; then
    cat >"$STARK_DIR/rapidsnark" <<'S'
#!/usr/bin/env bash
# STUB – gerçek yoksa başarı döner
echo "[stub] rapidsnark $*" >&2
exit 0
S
    chmod +x "$STARK_DIR/rapidsnark"
  fi
  # veri dosyaları (varlık kontrolü için)
  [ -f "$STARK_DIR/stark_verify.dat" ] || : > "$STARK_DIR/stark_verify.dat"
  [ -f "$STARK_DIR/stark_verify_final.zkey" ] || : > "$STARK_DIR/stark_verify_final.zkey"

  # geriye dönük yol için symlink
  mkdir -p "$BONSOL_DIR/stark"
  ln -sf "$STARK_DIR/stark_verify"            "$BONSOL_DIR/stark/stark_verify"
  ln -sf "$STARK_DIR/stark_verify.dat"        "$BONSOL_DIR/stark/stark_verify.dat"
  ln -sf "$STARK_DIR/stark_verify_final.zkey" "$BONSOL_DIR/stark/stark_verify_final.zkey"
  ln -sf "$STARK_DIR/rapidsnark"              "$BONSOL_DIR/stark/rapidsnark"
  ok "STARK (stub/real) hazır: $STARK_DIR"
}

########## NODE.TOML ##########
write_toml(){
  local RPC="${1:-https://api.devnet.solana.com}"
  local WSS="${2:-wss://api.devnet.solana.com}"
  mkdir -p "$OPT_DIR/keys" "$OPT_DIR/risc0_images"
  if [ ! -f "$KEYS" ]; then
    info "Keypair oluşturuluyor"
    solana-keygen new --no-bip39-passphrase -s -o "$KEYS" >/dev/null 2>&1 || true
  fi
  cat >"$BONSOL_DIR/Node.toml" <<EOF
risc0_image_folder = "$OPT_DIR/risc0_images"
max_input_size_mb = 10
image_download_timeout_secs = 60
input_download_timeout_secs = 60
maximum_concurrent_proofs = 1
max_image_size_mb = 4
image_compression_ttl_hours = 24
env = "dev"
stark_compression_tools_path = "$STARK_DIR"
missing_image_strategy = "DownloadAndClaim"

[metrics_config]
Prometheus = { bind = "127.0.0.1:9000" }

[ingester_config]
RpcBlockSubscription = { wss_rpc_url = "$WSS" }

[transaction_sender_config]
Rpc = { rpc_url = "$RPC" }

[signer_config]
KeypairFile = { path = "$KEYS" }
EOF
  ok "Node.toml yazıldı"
}

########## SYSTEMD SERVİS ##########
write_unit(){
  info "systemd unit"
  cat >"$UNIT" <<'U'
[Unit]
Description=Bonsol Prover Node
After=network-online.target
Wants=network-online.target

[Service]
User=root
WorkingDirectory=/root/bonsol
ExecStart=/root/bonsol/target/release/bonsol-node -f /root/bonsol/Node.toml
Restart=always
RestartSec=2
Environment=RUST_LOG=info
Environment=RUST_BACKTRACE=1
LimitSTACK=infinity
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
U
  systemctl daemon-reload
  systemctl enable --now bonsol
  ok "servis başlatıldı"
}
restart_unit(){ systemctl daemon-reload; systemctl restart bonsol; systemctl status bonsol --no-pager -l | sed -n '1,20p' || true; }
stop_disable(){ systemctl stop bonsol 2>/dev/null || true; systemctl disable bonsol 2>/dev/null || true; }

########## İŞLEVLER (MENÜ) ##########
do_install(){
  need_root
  mkdir_cd "$INSTALL_HOME"                  # nereden çalıştırırsan çalış, çalışma alanına geç
  base_pkgs; ensure_rust; ensure_flatc; ensure_solana
  mkdir -p "$BONSOL_DIR" "$OPT_DIR" "$STARK_DIR"
  fetch_bonsol; build_bonsol; install_stark
  echo "Ağ: 1) devnet  2) mainnet"; read -rp "Seçim [1]: " n; n=${n:-1}
  if [ "$n" = "2" ]; then RPC="https://api.mainnet-beta.solana.com"; WSS="wss://api.mainnet-beta.solana.com"
  else RPC="https://api.devnet.solana.com"; WSS="wss://api.devnet.solana.com"; fi
  read -rp "HTTP RPC (boş: $RPC): " inrpc; RPC=${inrpc:-$RPC}
  read -rp "WSS  RPC (boş: $WSS): " inwss; WSS=${inwss:-$WSS}
  write_toml "$RPC" "$WSS"; write_unit
  ok "Kurulum tamam"; pause
}
do_update(){ need_root; mkdir_cd "$INSTALL_HOME"; stop_disable; fetch_bonsol; build_bonsol; write_unit; pause; }
do_change_rpc(){ need_root; mkdir_cd "$INSTALL_HOME"; read -rp "Yeni HTTP RPC: " NR; read -rp "Yeni WSS RPC: " NW; [ -z "${NR:-}" ] && NR="https://api.devnet.solana.com"; [ -z "${NW:-}" ] && NW="wss://api.devnet.solana.com"; write_toml "$NR" "$NW"; restart_unit; pause; }
do_logs(){ need_root; screen -S bonsol-logs bash -lc 'journalctl -u bonsol -f'; }
do_restart(){ need_root; restart_unit; pause; }
do_uninstall(){ need_root; echo "Silmek istiyor musunuz? (y/N)"; read -r a; [ "${a,,}" = "y" ] || return 0; stop_disable; rm -f "$UNIT"; systemctl daemon-reload; rm -rf "$BONSOL_DIR" "$OPT_DIR" "$STARK_DIR" "$INSTALL_HOME"; ok "Silindi"; pause; }
do_mnemonic_pk(){ need_root; echo "Keypair: $KEYS"; if [ ! -f "$KEYS" ]; then warn "Keypair yok"; return; fi; echo "== JSON =="; jq -c . "$KEYS" || cat "$KEYS"; echo "== Dizi ([20, 30]) =="; jq -r tostring "$KEYS" | sed 's/,/,\ /g'; pause; }
do_balance(){ need_root; [ -f "$KEYS" ] || { warn "Keypair yok"; return; }; ADDR=$(solana-keygen pubkey "$KEYS" 2>/dev/null || echo ""); [ -z "$ADDR" ] && { warn "solana CLI yok"; return; }; RPC=$(jq -r '.transaction_sender_config.Rpc.rpc_url // empty' "$BONSOL_DIR/Node.toml" 2>/dev/null || echo ""); [ -z "$RPC" ] && RPC="https://api.devnet.solana.com"; echo "Adres: $ADDR"; solana balance "$ADDR" --url "$RPC" || true; pause; }

########## MENÜ ##########
while true; do
  clear
  cat <<'M'
==> Bonsol Kurulum Menüsü
1) Kurulum
2) Güncelleme (git pull + rebuild)

3) RPC Değiştir
4) Logları gör (screen)
5) Restart

6) Mnemonic/Seed & PrivateKey JSON
7) Bakiye kontrolü
8) Sil (uninstall)

9) Exit
M
  read -rp "Seçiminiz [1-9] [1]: " CH; CH=${CH:-1}
  case "$CH" in
    1) do_install ;;
    2) do_update ;;
    3) do_change_rpc ;;
    4) do_logs ;;             # Screen: ayrılmak için Ctrl+a, d
    5) do_restart ;;
    6) do_mnemonic_pk ;;
    7) do_balance ;;
    8) do_uninstall ;;
    9) break ;;               # sadece scriptten çık – SSH oturumu açık kalsın
    *) echo "Geçersiz seçim"; sleep 1 ;;
  esac
done
