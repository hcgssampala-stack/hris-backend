# =============================================================================
# Fase 2, langkah 1: samakan skema erp_hris_copy dengan schema.prisma
#
# Menjalankan migrasi gabungan Learning Management Fase 7A (6 tabel baru +
# kolom employee_documents.learning_item_id) ke database target NestJS/Prisma.
# Aman dijalankan berulang kali (idempoten).
#
# Jalankan dari PowerShell, di komputer yang punya akses ke Postgres 17 lokal:
#   .\01_run_schema_parity.ps1
#
# Bila psql tidak dikenali, isi $PsqlPath di bawah dengan path lengkap, contoh:
#   C:\Program Files\PostgreSQL\17\bin\psql.exe
# =============================================================================

param(
  [string]$PgHost = "localhost",
  [string]$PgPort = "5433",
  [string]$PgUser = "postgres",
  [string]$TargetDb = "erp_hris_copy",
  [string]$PsqlPath = "psql"
)

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$SqlFile = Join-Path $ScriptDir "00_learning_fase7a_idempotent.sql"

if (-not (Test-Path $SqlFile)) {
  Write-Error "Tidak ketemu file: $SqlFile"
  exit 1
}

if (-not $env:PGPASSWORD) {
  $SecurePw = Read-Host "Password Postgres untuk user '$PgUser'" -AsSecureString
  $env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
    [Runtime.InteropServices.Marshal]::SecureStringToBSTR($SecurePw))
}

Write-Host "Mengecek prasyarat di $TargetDb ..."
$precheckTables = @(
  "companies","performance_cycles","employees","positions","competencies",
  "competency_levels","learning_items","departments","curricula","employee_documents"
)

$tableList = ($precheckTables | ForEach-Object { "'$_'" }) -join ","
$checkTablesSql = "select string_agg(t, ', ') from unnest(array[$tableList]) as t where to_regclass('public.'||t) is null;"
$missingTables = & $PsqlPath -h $PgHost -p $PgPort -U $PgUser -d $TargetDb -t -A -c $checkTablesSql

if ($missingTables -and $missingTables.Trim() -ne "") {
  Write-Warning "Tabel prasyarat berikut TIDAK ditemukan di $TargetDb : $missingTables"
  Write-Warning "Migrasi ini mengasumsikan tabel-tabel itu sudah ada. Hentikan dan periksa dulu sebelum lanjut."
  $ans = Read-Host "Tetap lanjutkan? (ketik 'ya' untuk lanjut)"
  if ($ans -ne "ya") { exit 1 }
}

Write-Host "Menjalankan migrasi skema (idempoten) ke $TargetDb ..."
& $PsqlPath -h $PgHost -p $PgPort -U $PgUser -d $TargetDb -v ON_ERROR_STOP=1 -f $SqlFile

if ($LASTEXITCODE -eq 0) {
  Write-Host "Selesai. 6 tabel Learning Fase 7A dan kolom employee_documents.learning_item_id sudah tersinkron di $TargetDb." -ForegroundColor Green
} else {
  Write-Error "psql keluar dengan kode $LASTEXITCODE. Periksa pesan error di atas."
}
