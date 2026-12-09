# =============================================================================
# Fase 2, langkah 2: pindahkan data riil dari erp_hris_dev ke erp_hris_copy
#
# Memakai pg_dump --data-only --disable-triggers supaya urutan foreign key
# tidak jadi masalah (trigger FK dan trigger audit dimatikan sementara saat
# load, lalu otomatis dinyalakan lagi oleh pg_dump sendiri di akhir file dump).
# Harus jalan sebagai user superuser (postgres) karena mematikan trigger
# butuh hak itu.
#
# JALANKAN 01_run_schema_parity.ps1 DULU sebelum skrip ini, supaya 6 tabel
# Learning Fase 7A dan kolom employee_documents.learning_item_id sudah ada
# di erp_hris_copy sebelum datanya dipindah.
#
# PENTING: skrip ini mengasumsikan tabel-tabel di erp_hris_copy masih KOSONG.
# Bila sudah ada data (misalnya data uji coba), restore akan gagal karena
# primary key bentrok -- itu kegagalan yang aman (tidak menimpa diam-diam),
# tapi berarti Bapak perlu kosongkan dulu tabel yang relevan atau jalankan
# ulang dari database erp_hris_copy yang baru.
#
# Jalankan dari PowerShell:
#   .\02_migrate_data.ps1
#
# Bila pg_dump/psql tidak dikenali, isi $PgBinPath di bawah, contoh:
#   C:\Program Files\PostgreSQL\17\bin
# =============================================================================

param(
  [string]$PgHost = "localhost",
  [string]$PgPort = "5433",
  [string]$PgUser = "postgres",
  [string]$SourceDb = "erp_hris_dev",
  [string]$TargetDb = "erp_hris_copy",
  [string]$PgBinPath = ""
)

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$DumpFile = Join-Path $ScriptDir ("data_dump_{0}.sql" -f (Get-Date -Format "yyyyMMdd_HHmmss"))

function Resolve-Tool($name) {
  if ($PgBinPath -ne "") {
    $p = Join-Path $PgBinPath "$name.exe"
    if (Test-Path $p) { return $p }
  }
  return $name
}

$PgDump = Resolve-Tool "pg_dump"
$Psql = Resolve-Tool "psql"

if (-not $env:PGPASSWORD) {
  $SecurePw = Read-Host "Password Postgres untuk user '$PgUser'" -AsSecureString
  $env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
    [Runtime.InteropServices.Marshal]::SecureStringToBSTR($SecurePw))
}

Write-Host "Mengecek apakah $TargetDb kosong atau sudah berisi data ..."
$countSql = "select coalesce(sum(n_live_tup), 0) from pg_stat_user_tables where schemaname = 'public';"
$rowCount = & $Psql -h $PgHost -p $PgPort -U $PgUser -d $TargetDb -t -A -c $countSql
$rowCount = $rowCount.Trim()

if ($rowCount -ne "0" -and $rowCount -ne "") {
  Write-Warning "$TargetDb sepertinya sudah berisi data (perkiraan $rowCount baris di semua tabel public, angka ini dari statistik planner jadi hanya perkiraan kasar)."
  Write-Warning "Melanjutkan bisa gagal karena bentrok primary key, atau berhasil menambah tanpa menimpa (tergantung tabel mana yang sudah ada datanya)."
  $ans = Read-Host "Tetap lanjutkan? (ketik 'ya' untuk lanjut)"
  if ($ans -ne "ya") { exit 1 }
}

Write-Host "Mengambil data dari $SourceDb ke $DumpFile ..."
& $PgDump --data-only --disable-triggers --no-owner --no-privileges `
  -h $PgHost -p $PgPort -U $PgUser -d $SourceDb -f $DumpFile

if ($LASTEXITCODE -ne 0) {
  Write-Error "pg_dump gagal dengan kode $LASTEXITCODE."
  exit 1
}
Write-Host "Dump selesai: $DumpFile ($((Get-Item $DumpFile).Length / 1MB) MB)"

Write-Host "Memuat data ke $TargetDb ..."
$LogFile = $DumpFile -replace '\.sql$', '_restore.log'
& $Psql -h $PgHost -p $PgPort -U $PgUser -d $TargetDb -v ON_ERROR_STOP=0 -f $DumpFile *> $LogFile

$errorLines = Select-String -Path $LogFile -Pattern "^psql:.*ERROR:" -SimpleMatch:$false
if ($errorLines) {
  Write-Warning "Ada error saat restore. Ringkasan (lihat $LogFile untuk detail lengkap):"
  $errorLines | Select-Object -First 30 | ForEach-Object { Write-Host "  $($_.Line)" -ForegroundColor Yellow }
  Write-Host ""
  Write-Host "Setiap baris error menyebutkan nama tabel dan kolomnya. Kirim isi $LogFile ke saya" -ForegroundColor Cyan
  Write-Host "supaya saya bisa siapkan perbaikan per tabel (biasanya karena kolom di tabel lama" -ForegroundColor Cyan
  Write-Host "sudah tidak ada lagi di skema baru, atau sebaliknya)." -ForegroundColor Cyan
} else {
  Write-Host "Restore selesai tanpa error. Data dari $SourceDb sudah masuk ke $TargetDb." -ForegroundColor Green
}

Write-Host ""
Write-Host "Catatan: file dump ($DumpFile) dan log ($LogFile) sengaja tidak dihapus otomatis," -ForegroundColor Gray
Write-Host "untuk jaga-jaga kalau perlu diperiksa ulang atau dijalankan ulang sebagian." -ForegroundColor Gray
