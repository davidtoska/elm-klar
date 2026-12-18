package platform

import (
	"container/list"
	"database/sql"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
	_ "modernc.org/sqlite"
)

var validAppNameRe = regexp.MustCompile(`^[a-z][a-z0-9_-]{0,31}$`)

const sqliteMagicHeader = "SQLite format 3\x00"

// DBStats summarizes one tenant app database file.
type DBStats struct {
	AppName       string `json:"appName"`
	TenantID      int64  `json:"tenantId"`
	Path          string `json:"-"`
	Exists        bool   `json:"exists"`
	SizeBytes     int64  `json:"sizeBytes"`
	SchemaVersion int    `json:"schemaVersion"`
	Open          bool   `json:"open"`
}

type tenantDBKey struct {
	appName  string
	tenantID int64
}

type tenantDBEntry struct {
	key  tenantDBKey
	db   *sql.DB
	refs int
}

// TenantDBPool manages per-(app, tenant) SQLite files under <DataDir>/tenants/<appName>/tenant_<id>.sqlite.
// Connections are opened on demand, migrated automatically using the app's []klar.Migration, and
// cached in an LRU pool up to MaxOpen connections.
type TenantDBPool struct {
	dataDir string
	maxOpen int
	now     func() time.Time

	mu         sync.Mutex
	migrations map[string][]klar.Migration
	entries    map[tenantDBKey]*list.Element
	lru        *list.List
	onEvict    []func(appName string, tenantID int64)
	closed     bool

	keyLocksMu sync.Mutex
	keyLocks   map[tenantDBKey]*sync.Mutex
}

// NewTenantDBPool creates a new database-per-tenant connection pool rooted at dataDir.
func NewTenantDBPool(dataDir string, maxOpen int, now func() time.Time) *TenantDBPool {
	if maxOpen <= 0 {
		maxOpen = 64
	}
	if now == nil {
		now = time.Now
	}
	return &TenantDBPool{
		dataDir:    dataDir,
		maxOpen:    maxOpen,
		now:        now,
		migrations: map[string][]klar.Migration{},
		entries:    map[tenantDBKey]*list.Element{},
		lru:        list.New(),
		keyLocks:   map[tenantDBKey]*sync.Mutex{},
	}
}

// OnEvict registers a callback invoked (outside pool locks) whenever a tenant DB handle
// is closed due to LRU eviction, deletion, restore, or pool shutdown.
func (pool *TenantDBPool) OnEvict(fn func(appName string, tenantID int64)) {
	if fn == nil {
		return
	}
	pool.mu.Lock()
	pool.onEvict = append(pool.onEvict, fn)
	pool.mu.Unlock()
}

func (pool *TenantDBPool) cloneHooksLocked() []func(string, int64) {
	if len(pool.onEvict) == 0 {
		return nil
	}
	hooks := make([]func(string, int64), len(pool.onEvict))
	copy(hooks, pool.onEvict)
	return hooks
}

func (pool *TenantDBPool) keyLock(key tenantDBKey) *sync.Mutex {
	pool.keyLocksMu.Lock()
	defer pool.keyLocksMu.Unlock()
	if pool.keyLocks == nil {
		pool.keyLocks = map[tenantDBKey]*sync.Mutex{}
	}
	m, ok := pool.keyLocks[key]
	if !ok {
		m = &sync.Mutex{}
		pool.keyLocks[key] = m
	}
	return m
}

func (pool *TenantDBPool) runEvictHooks(keys []tenantDBKey, hooks []func(string, int64)) {
	if len(keys) == 0 || len(hooks) == 0 {
		return
	}
	for _, k := range keys {
		for _, fn := range hooks {
			fn(k.appName, k.tenantID)
		}
	}
}

// ValidateAppName checks that appName matches ^[a-z][a-z0-9_-]{0,31}$.
func ValidateAppName(appName string) error {
	if !validAppNameRe.MatchString(appName) {
		return fmt.Errorf("platform: invalid app name %q", appName)
	}
	return nil
}

// RegisterMigrations registers the schema migrations for a mounted app.
func (pool *TenantDBPool) RegisterMigrations(appName string, migrations []klar.Migration) error {
	if err := ValidateAppName(appName); err != nil {
		return err
	}
	for i, m := range migrations {
		if m.Version != i+1 {
			return fmt.Errorf("platform: app %q migration %q has version %d, expected %d", appName, m.Name, m.Version, i+1)
		}
	}
	pool.mu.Lock()
	defer pool.mu.Unlock()
	copied := make([]klar.Migration, len(migrations))
	copy(copied, migrations)
	pool.migrations[appName] = copied
	return nil
}

// DBPath returns the validated filesystem path for (appName, tenantID) without opening it.
func (pool *TenantDBPool) DBPath(appName string, tenantID int64) (string, error) {
	if err := ValidateAppName(appName); err != nil {
		return "", err
	}
	if tenantID <= 0 {
		return "", fmt.Errorf("platform: invalid tenant id %d", tenantID)
	}
	baseDir := filepath.Clean(filepath.Join(pool.dataDir, "tenants", appName))
	filename := fmt.Sprintf("tenant_%d.sqlite", tenantID)
	full := filepath.Clean(filepath.Join(baseDir, filename))
	if filepath.Dir(full) != baseDir {
		return "", fmt.Errorf("platform: invalid tenant db path")
	}
	return full, nil
}

// Open returns a pooled, migrated *sql.DB for (appName, tenantID), creating the file on demand.
func (pool *TenantDBPool) Open(appName string, tenantID int64) (*sql.DB, error) {
	db, release, err := pool.Acquire(appName, tenantID)
	if err != nil {
		return nil, err
	}
	release()
	return db, nil
}

// Acquire returns a pooled, migrated *sql.DB pinned in the pool until release is called,
// preventing LRU eviction from closing a handle while an in-flight request is using it.
func (pool *TenantDBPool) Acquire(appName string, tenantID int64) (*sql.DB, func(), error) {
	path, err := pool.DBPath(appName, tenantID)
	if err != nil {
		return nil, nil, err
	}

	key := tenantDBKey{appName: appName, tenantID: tenantID}
	keyMu := pool.keyLock(key)
	keyMu.Lock()
	defer keyMu.Unlock()
	return pool.acquireUnlocked(key, path)
}

// acquireUnlocked assumes the caller already holds keyMu (strictly ordered before pool.mu).
func (pool *TenantDBPool) acquireUnlocked(key tenantDBKey, path string) (*sql.DB, func(), error) {
	pool.mu.Lock()
	if pool.closed {
		pool.mu.Unlock()
		return nil, nil, fmt.Errorf("platform: tenant db pool is closed")
	}
	if elem, ok := pool.entries[key]; ok {
		pool.lru.MoveToFront(elem)
		entry := elem.Value.(*tenantDBEntry)
		entry.refs++
		release := pool.makeRelease(entry)
		pool.mu.Unlock()
		return entry.db, release, nil
	}
	migs := append([]klar.Migration(nil), pool.migrations[key.appName]...)
	pool.mu.Unlock()

	db, err := openAndMigrateTenantDB(path, migs, pool.now())
	if err != nil {
		return nil, nil, err
	}

	pool.mu.Lock()
	if pool.closed {
		pool.mu.Unlock()
		_ = db.Close()
		return nil, nil, fmt.Errorf("platform: tenant db pool is closed")
	}
	if elem, ok := pool.entries[key]; ok {
		pool.lru.MoveToFront(elem)
		entry := elem.Value.(*tenantDBEntry)
		entry.refs++
		release := pool.makeRelease(entry)
		pool.mu.Unlock()
		_ = db.Close()
		return entry.db, release, nil
	}

	entry := &tenantDBEntry{key: key, db: db, refs: 1}
	elem := pool.lru.PushFront(entry)
	pool.entries[key] = elem
	release := pool.makeRelease(entry)
	evicted, hooks := pool.evictIdleLocked()
	pool.mu.Unlock()
	pool.runEvictHooks(evicted, hooks)
	return db, release, nil
}

func (pool *TenantDBPool) makeRelease(entry *tenantDBEntry) func() {
	var once sync.Once
	return func() {
		once.Do(func() {
			pool.mu.Lock()
			if entry.refs > 0 {
				entry.refs--
			}
			evicted, hooks := pool.evictIdleLocked()
			pool.mu.Unlock()
			pool.runEvictHooks(evicted, hooks)
		})
	}
}

func (pool *TenantDBPool) evictIdleLocked() ([]tenantDBKey, []func(string, int64)) {
	var evictedKeys []tenantDBKey
	for pool.lru.Len() > pool.maxOpen {
		evicted := false
		for elem := pool.lru.Back(); elem != nil; elem = elem.Prev() {
			entry := elem.Value.(*tenantDBEntry)
			if entry.refs == 0 {
				pool.lru.Remove(elem)
				delete(pool.entries, entry.key)
				_ = entry.db.Close()
				evictedKeys = append(evictedKeys, entry.key)
				evicted = true
				break
			}
		}
		if !evicted {
			break
		}
	}
	if len(evictedKeys) == 0 || len(pool.onEvict) == 0 {
		return evictedKeys, nil
	}
	return evictedKeys, pool.cloneHooksLocked()
}

// MigrateExisting scans <DataDir>/tenants/<appName>/tenant_*.sqlite and runs any pending
// migrations for existing tenant databases on startup.
func (pool *TenantDBPool) MigrateExisting(appName string) error {
	if err := ValidateAppName(appName); err != nil {
		return err
	}
	dir := filepath.Join(pool.dataDir, "tenants", appName)
	entries, err := os.ReadDir(dir)
	if os.IsNotExist(err) {
		return nil
	}
	if err != nil {
		return fmt.Errorf("platform: read tenant db dir: %w", err)
	}
	for _, e := range entries {
		if e.IsDir() {
			continue
		}
		name := e.Name()
		if !strings.HasPrefix(name, "tenant_") || !strings.HasSuffix(name, ".sqlite") {
			continue
		}
		idPart := strings.TrimSuffix(strings.TrimPrefix(name, "tenant_"), ".sqlite")
		var tid int64
		if _, err := fmt.Sscanf(idPart, "%d", &tid); err != nil || fmt.Sprintf("%d", tid) != idPart || tid <= 0 {
			continue
		}
		if _, err := pool.Open(appName, tid); err != nil {
			return fmt.Errorf("platform: migrate app %s tenant %d: %w", appName, tid, err)
		}
	}
	return nil
}

// Backup writes a consistent online SQLite snapshot of (appName, tenantID) to destPath using VACUUM INTO.
func (pool *TenantDBPool) Backup(appName string, tenantID int64, destPath string) error {
	if strings.TrimSpace(destPath) == "" {
		return fmt.Errorf("platform: backup destination path is empty")
	}
	db, release, err := pool.Acquire(appName, tenantID)
	if err != nil {
		return err
	}
	defer release()
	destDir := filepath.Dir(destPath)
	if destDir != "." {
		if err := os.MkdirAll(destDir, 0o700); err != nil {
			return fmt.Errorf("platform: create backup dir: %w", err)
		}
	}
	tmpDir, err := os.MkdirTemp(destDir, ".klar-backup-*")
	if err != nil {
		return fmt.Errorf("platform: create backup temp dir: %w", err)
	}
	defer os.RemoveAll(tmpDir)

	tmpFile := filepath.Join(tmpDir, "snapshot.sqlite")
	if _, err := db.Exec(`VACUUM INTO ?`, filepath.ToSlash(tmpFile)); err != nil {
		return fmt.Errorf("platform: vacuum into backup: %w", err)
	}
	if err := os.Rename(tmpFile, destPath); err != nil {
		return fmt.Errorf("platform: move backup into place: %w", err)
	}
	return nil
}

// ExportBytes returns a consistent SQLite file snapshot of (appName, tenantID) via VACUUM INTO.
// Returns os.ErrNotExist if the tenant database file does not exist on disk.
func (pool *TenantDBPool) ExportBytes(appName string, tenantID int64) ([]byte, error) {
	path, err := pool.DBPath(appName, tenantID)
	if err != nil {
		return nil, err
	}
	if _, err := os.Stat(path); err != nil {
		return nil, err
	}
	db, release, err := pool.Acquire(appName, tenantID)
	if err != nil {
		return nil, err
	}
	defer release()
	tmpRoot := filepath.Join(pool.dataDir, ".tmp")
	if err := os.MkdirAll(tmpRoot, 0o700); err != nil {
		return nil, fmt.Errorf("platform: create export tmp root: %w", err)
	}
	tmpDir, err := os.MkdirTemp(tmpRoot, "klar-export-*")
	if err != nil {
		return nil, fmt.Errorf("platform: create export temp dir: %w", err)
	}
	defer os.RemoveAll(tmpDir)

	tmpFile := filepath.Join(tmpDir, "export.sqlite")
	if _, err := db.Exec(`VACUUM INTO ?`, filepath.ToSlash(tmpFile)); err != nil {
		return nil, fmt.Errorf("platform: vacuum into export: %w", err)
	}
	data, err := os.ReadFile(tmpFile)
	if err != nil {
		return nil, fmt.Errorf("platform: read exported sqlite: %w", err)
	}
	return data, nil
}

// Restore validates sqliteBytes (SQLite magic header + read-only PRAGMA integrity_check + trigger check
// + migration validation on a staged file), checks that no active requests hold the database handle,
// backs up the live database, atomically replaces it, and re-opens + verifies it (rolling back on failure).
func (pool *TenantDBPool) Restore(appName string, tenantID int64, sqliteBytes []byte) error {
	if len(sqliteBytes) < len(sqliteMagicHeader) || string(sqliteBytes[:len(sqliteMagicHeader)]) != sqliteMagicHeader {
		return fmt.Errorf("platform: invalid sqlite file header")
	}
	targetPath, err := pool.DBPath(appName, tenantID)
	if err != nil {
		return err
	}
	targetDir := filepath.Dir(targetPath)
	if err := os.MkdirAll(targetDir, 0o700); err != nil {
		return fmt.Errorf("platform: create tenant db dir: %w", err)
	}

	// Stage and verify integrity BEFORE touching the live database.
	tmpFile, err := os.CreateTemp(targetDir, ".restore-*.sqlite")
	if err != nil {
		return fmt.Errorf("platform: create staging restore file: %w", err)
	}
	tmpPath := tmpFile.Name()
	cleanupTmp := func() {
		_ = os.Remove(tmpPath)
		_ = os.Remove(tmpPath + "-wal")
		_ = os.Remove(tmpPath + "-shm")
	}
	if _, err := tmpFile.Write(sqliteBytes); err != nil {
		_ = tmpFile.Close()
		cleanupTmp()
		return fmt.Errorf("platform: write staging restore file: %w", err)
	}
	if err := tmpFile.Sync(); err != nil {
		_ = tmpFile.Close()
		cleanupTmp()
		return fmt.Errorf("platform: sync staging restore file: %w", err)
	}
	if err := tmpFile.Close(); err != nil {
		cleanupTmp()
		return fmt.Errorf("platform: close staging restore file: %w", err)
	}

	if err := checkSQLiteIntegrity(tmpPath); err != nil {
		cleanupTmp()
		return fmt.Errorf("platform: restored database failed integrity check: %w", err)
	}

	// Copy registered migrations and run openAndMigrateTenantDB on the STAGED file first.
	pool.mu.Lock()
	if pool.closed {
		pool.mu.Unlock()
		cleanupTmp()
		return fmt.Errorf("platform: tenant db pool is closed")
	}
	migs := append([]klar.Migration(nil), pool.migrations[appName]...)
	pool.mu.Unlock()

	stagedDB, err := openAndMigrateTenantDB(tmpPath, migs, pool.now())
	if err != nil {
		cleanupTmp()
		return fmt.Errorf("platform: staged database migration failed: %w", err)
	}
	_, _ = stagedDB.Exec(`PRAGMA wal_checkpoint(TRUNCATE)`)
	if err := stagedDB.Close(); err != nil {
		cleanupTmp()
		return fmt.Errorf("platform: close staged database: %w", err)
	}
	_ = os.Remove(tmpPath + "-wal")
	_ = os.Remove(tmpPath + "-shm")
	if err := checkSQLiteIntegrity(tmpPath); err != nil {
		cleanupTmp()
		return fmt.Errorf("platform: migrated staged database failed integrity check: %w", err)
	}

	// Swap atomically under key + pool lock, refusing to force-close an in-use handle.
	key := tenantDBKey{appName: appName, tenantID: tenantID}
	keyMu := pool.keyLock(key)
	keyMu.Lock()
	defer keyMu.Unlock()

	bakPath := targetPath + ".bak"
	hadBak := false

	pool.mu.Lock()
	if pool.closed {
		pool.mu.Unlock()
		cleanupTmp()
		return fmt.Errorf("platform: tenant db pool is closed")
	}
	var evictHooks []func(string, int64)
	if elem, ok := pool.entries[key]; ok {
		entry := elem.Value.(*tenantDBEntry)
		if entry.refs > 0 {
			pool.mu.Unlock()
			cleanupTmp()
			return &klar.Problem{
				Status:  http.StatusConflict,
				Code:    "databaseBusy",
				Message: "Tenant database is currently in use; retry restore shortly.",
				Fields:  map[string]string{},
			}
		}
		_, _ = entry.db.Exec(`PRAGMA wal_checkpoint(TRUNCATE)`)
		pool.lru.Remove(elem)
		delete(pool.entries, key)
		_ = entry.db.Close()
		evictHooks = append(evictHooks, pool.onEvict...)
	}

	// Back up existing targetPath to targetPath + ".bak" before replacing.
	if _, statErr := os.Stat(targetPath); statErr == nil {
		_ = os.Remove(bakPath)
		if err := os.Rename(targetPath, bakPath); err != nil {
			pool.mu.Unlock()
			pool.runEvictHooks([]tenantDBKey{key}, evictHooks)
			cleanupTmp()
			return fmt.Errorf("platform: backup existing database before restore: %w", err)
		}
		hadBak = true
	}
	// Remove stale WAL/SHM files so old WAL frames cannot replay onto the restored file.
	_ = os.Remove(targetPath + "-wal")
	_ = os.Remove(targetPath + "-shm")
	if err := os.Rename(tmpPath, targetPath); err != nil {
		if hadBak {
			_ = os.Rename(bakPath, targetPath)
		}
		pool.mu.Unlock()
		pool.runEvictHooks([]tenantDBKey{key}, evictHooks)
		cleanupTmp()
		return fmt.Errorf("platform: atomic rename restore file: %w", err)
	}
	_ = os.Remove(tmpPath + "-wal")
	_ = os.Remove(tmpPath + "-shm")
	pool.mu.Unlock()
	pool.runEvictHooks([]tenantDBKey{key}, evictHooks)

	rollbackBak := func() {
		if !hadBak {
			_ = os.Remove(targetPath)
			_ = os.Remove(targetPath + "-wal")
			_ = os.Remove(targetPath + "-shm")
			return
		}
		pool.mu.Lock()
		var hooks []func(string, int64)
		var evicted bool
		if elem, ok := pool.entries[key]; ok {
			entry := elem.Value.(*tenantDBEntry)
			if entry.refs == 0 {
				pool.lru.Remove(elem)
				delete(pool.entries, key)
				_ = entry.db.Close()
				hooks = append(hooks, pool.onEvict...)
				evicted = true
			}
		}
		_ = os.Remove(targetPath)
		_ = os.Remove(targetPath + "-wal")
		_ = os.Remove(targetPath + "-shm")
		_ = os.Rename(bakPath, targetPath)
		pool.mu.Unlock()
		if evicted {
			pool.runEvictHooks([]tenantDBKey{key}, hooks)
		}
	}

	// Re-open through pool (pinned, under keyMu) and verify integrity once more.
	db, release, err := pool.acquireUnlocked(key, targetPath)
	if err != nil {
		rollbackBak()
		return fmt.Errorf("platform: reopen restored database: %w", err)
	}
	var integrity string
	scanErr := db.QueryRow(`PRAGMA integrity_check`).Scan(&integrity)
	release()
	if scanErr != nil {
		rollbackBak()
		return fmt.Errorf("platform: verify restored database: %w", scanErr)
	}
	if integrity != "ok" {
		rollbackBak()
		return fmt.Errorf("platform: restored database integrity_check=%q", integrity)
	}
	if hadBak {
		_ = os.Remove(bakPath)
	}
	return nil
}

// DeleteTenantDB closes any open handle and removes the .sqlite, -wal, and -shm files cleanly.
func (pool *TenantDBPool) DeleteTenantDB(appName string, tenantID int64) error {
	targetPath, err := pool.DBPath(appName, tenantID)
	if err != nil {
		return err
	}
	key := tenantDBKey{appName: appName, tenantID: tenantID}
	keyMu := pool.keyLock(key)
	keyMu.Lock()
	defer keyMu.Unlock()

	pool.mu.Lock()
	var hooks []func(string, int64)
	var evicted bool
	if elem, ok := pool.entries[key]; ok {
		entry := elem.Value.(*tenantDBEntry)
		if entry.refs > 0 {
			pool.mu.Unlock()
			return &klar.Problem{
				Status:  http.StatusConflict,
				Code:    "databaseBusy",
				Message: "Tenant database is currently in use; retry delete shortly.",
				Fields:  map[string]string{},
			}
		}
		pool.lru.Remove(elem)
		delete(pool.entries, key)
		_ = entry.db.Close()
		hooks = append(hooks, pool.onEvict...)
		evicted = true
	}
	pool.mu.Unlock()
	if evicted {
		pool.runEvictHooks([]tenantDBKey{key}, hooks)
	}

	var firstErr error
	for _, suffix := range []string{"", "-wal", "-shm", ".bak"} {
		if err := os.Remove(targetPath + suffix); err != nil && !os.IsNotExist(err) && firstErr == nil {
			firstErr = err
		}
	}
	return firstErr
}

// Stats returns file size, schema migration version, and open status for (appName, tenantID).
func (pool *TenantDBPool) Stats(appName string, tenantID int64) (DBStats, error) {
	targetPath, err := pool.DBPath(appName, tenantID)
	if err != nil {
		return DBStats{}, err
	}
	stats := DBStats{
		AppName:  appName,
		TenantID: tenantID,
		Path:     targetPath,
	}

	pool.mu.Lock()
	key := tenantDBKey{appName: appName, tenantID: tenantID}
	elem, isOpen := pool.entries[key]
	var openDB *sql.DB
	var release func()
	if isOpen {
		entry := elem.Value.(*tenantDBEntry)
		entry.refs++
		openDB = entry.db
		release = pool.makeRelease(entry)
	}
	pool.mu.Unlock()
	if release != nil {
		defer release()
	}

	stats.Open = isOpen
	info, err := os.Stat(targetPath)
	if err != nil {
		if os.IsNotExist(err) {
			return stats, nil
		}
		return stats, err
	}
	stats.Exists = true
	stats.SizeBytes = info.Size()
	if walInfo, err := os.Stat(targetPath + "-wal"); err == nil {
		stats.SizeBytes += walInfo.Size()
	}

	if openDB != nil {
		_ = openDB.QueryRow(`SELECT COALESCE(MAX(version), 0) FROM schema_migrations`).Scan(&stats.SchemaVersion)
	} else {
		// Read schema version without mutating or keeping the handle open.
		dsn := sqliteURI(targetPath, "mode=ro&_pragma=busy_timeout(5000)&_pragma=trusted_schema(0)")
		if ro, err := sql.Open("sqlite", dsn); err == nil {
			_ = ro.QueryRow(`SELECT COALESCE(MAX(version), 0) FROM schema_migrations`).Scan(&stats.SchemaVersion)
			_ = ro.Close()
		}
	}
	return stats, nil
}

// Close closes every open tenant database connection in the pool.
func (pool *TenantDBPool) Close() error {
	pool.mu.Lock()
	pool.closed = true
	var firstErr error
	var evicted []tenantDBKey
	for elem := pool.lru.Front(); elem != nil; elem = elem.Next() {
		entry := elem.Value.(*tenantDBEntry)
		if err := entry.db.Close(); err != nil && firstErr == nil {
			firstErr = err
		}
		evicted = append(evicted, entry.key)
	}
	pool.entries = map[tenantDBKey]*list.Element{}
	pool.lru.Init()
	hooks := pool.cloneHooksLocked()
	pool.mu.Unlock()
	pool.runEvictHooks(evicted, hooks)
	return firstErr
}

func checkSQLiteIntegrity(path string) error {
	dsn := sqliteURI(path, "mode=ro&_pragma=busy_timeout(5000)&_pragma=trusted_schema(0)&_pragma=query_only(1)")
	db, err := sql.Open("sqlite", dsn)
	if err != nil {
		return err
	}
	defer db.Close()
	rows, err := db.Query(`PRAGMA integrity_check`)
	if err != nil {
		return err
	}
	var results []string
	for rows.Next() {
		var res string
		if err := rows.Scan(&res); err != nil {
			rows.Close()
			return err
		}
		results = append(results, res)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return err
	}
	if len(results) != 1 || results[0] != "ok" {
		return fmt.Errorf("integrity_check returned %v", results)
	}
	var triggerCount int
	if err := db.QueryRow(`SELECT COUNT(*) FROM sqlite_master WHERE type = 'trigger'`).Scan(&triggerCount); err != nil {
		return err
	}
	if triggerCount > 0 {
		return fmt.Errorf("disallowed sqlite triggers found (%d)", triggerCount)
	}
	return nil
}

func openAndMigrateTenantDB(path string, migrations []klar.Migration, now time.Time) (*sql.DB, error) {
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return nil, fmt.Errorf("platform: create tenant db dir: %w", err)
	}
	dsn := sqliteURI(path, "_pragma=busy_timeout(5000)&_pragma=foreign_keys(1)&_pragma=journal_mode(WAL)&_pragma=synchronous(NORMAL)&_pragma=trusted_schema(0)&_txlock=immediate")
	db, err := sql.Open("sqlite", dsn)
	if err != nil {
		return nil, fmt.Errorf("platform: open tenant sqlite: %w", err)
	}
	db.SetMaxOpenConns(4)
	db.SetMaxIdleConns(4)
	if _, err := db.Exec(`CREATE TABLE IF NOT EXISTS schema_migrations(version INTEGER PRIMARY KEY, name TEXT NOT NULL, applied_at TEXT NOT NULL)`); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("platform: init tenant schema_migrations: %w", err)
	}
	var current int
	if err := db.QueryRow(`SELECT COALESCE(MAX(version), 0) FROM schema_migrations`).Scan(&current); err != nil {
		_ = db.Close()
		return nil, err
	}
	if current > len(migrations) {
		_ = db.Close()
		return nil, fmt.Errorf("platform: tenant db at schema %d, app knows only %d", current, len(migrations))
	}
	for _, m := range migrations[current:] {
		tx, err := db.Begin()
		if err != nil {
			_ = db.Close()
			return nil, err
		}
		if _, err := tx.Exec(m.SQL); err != nil {
			_ = tx.Rollback()
			_ = db.Close()
			return nil, fmt.Errorf("platform: migration %d %s: %w", m.Version, m.Name, err)
		}
		if _, err := tx.Exec(`INSERT INTO schema_migrations(version,name,applied_at) VALUES(?,?,?)`, m.Version, m.Name, stamp(now)); err != nil {
			_ = tx.Rollback()
			_ = db.Close()
			return nil, err
		}
		if err := tx.Commit(); err != nil {
			_ = db.Close()
			return nil, err
		}
	}
	return db, nil
}
