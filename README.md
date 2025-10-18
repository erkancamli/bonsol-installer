# Bonsol Prover Installer

Kurulum (Ubuntu 22.04/24.04, root):
```bash
bash <(curl -fsSL https://raw.githubusercontent.com/erkancamli/bonsol-installer/main/install_bonsol.sh)
Özellikler:

Klasör bağımsız, otomatik dizin oluşturma

Rust/flatc/Solana CLI kontrolü

STARK tools gerçek/yoksa stub ile servis düşmeden çalışır

screen içinde log (Ctrl+a, d ile menüye dönüş)

Exit menüde sadece scriptten çıkar, SSH kapanmaz

Menü:

Kurulum • 2) Güncelleme • 3) RPC Değiştir • 4) Logları gör (screen)

Restart • 6) Mnemonic/Seed & PrivateKey JSON • 7) Bakiye • 8) Uninstall • 9) Exit
