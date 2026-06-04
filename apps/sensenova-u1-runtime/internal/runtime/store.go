package runtime

import (
	"database/sql"
	"errors"
	"time"

	_ "modernc.org/sqlite"
)

type Task struct {
	ID             string     `json:"id"`
	Kind           int        `json:"kind"`
	Status         TaskStatus `json:"status"`
	CreatedAt      string     `json:"created_at"`
	UpdatedAt      string     `json:"updated_at"`
	StartedAt      string     `json:"started_at,omitempty"`
	FinishedAt     string     `json:"finished_at,omitempty"`
	Prompt         string     `json:"prompt,omitempty"`
	InputImage      string     `json:"input_image,omitempty"`
	OutputPath      string     `json:"output_path,omitempty"`
	Width          int        `json:"width,omitempty"`
	Height         int        `json:"height,omitempty"`
	Steps          int        `json:"steps,omitempty"`
	Seed           int        `json:"seed,omitempty"`
	TimeoutSeconds int        `json:"timeout_seconds,omitempty"`
	PID            int        `json:"pid,omitempty"`
	ReturnCode     int        `json:"return_code,omitempty"`
	LogPath        string     `json:"log_path,omitempty"`
	Error          string     `json:"error,omitempty"`
}

type Store struct {
	db *sql.DB
}

func OpenStore(path string) (*Store, error) {
	db, err := sql.Open("sqlite", path)
	if err != nil {
		return nil, err
	}
	store := &Store{db: db}
	if err := store.init(); err != nil {
		db.Close()
		return nil, err
	}
	return store, nil
}

func (s *Store) Close() error {
	return s.db.Close()
}

func (s *Store) init() error {
	_, err := s.db.Exec(`
PRAGMA journal_mode=WAL;
CREATE TABLE IF NOT EXISTS tasks (
  id TEXT PRIMARY KEY,
  kind INTEGER NOT NULL,
  status INTEGER NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  started_at TEXT NOT NULL DEFAULT '',
  finished_at TEXT NOT NULL DEFAULT '',
  prompt TEXT NOT NULL DEFAULT '',
  input_image TEXT NOT NULL DEFAULT '',
  output_path TEXT NOT NULL DEFAULT '',
  width INTEGER NOT NULL DEFAULT 0,
  height INTEGER NOT NULL DEFAULT 0,
  steps INTEGER NOT NULL DEFAULT 0,
  seed INTEGER NOT NULL DEFAULT 0,
  timeout_seconds INTEGER NOT NULL DEFAULT 0,
  pid INTEGER NOT NULL DEFAULT 0,
  return_code INTEGER NOT NULL DEFAULT 0,
  log_path TEXT NOT NULL DEFAULT '',
  error TEXT NOT NULL DEFAULT ''
);
CREATE INDEX IF NOT EXISTS idx_tasks_status_created ON tasks(status, created_at);
`)
	return err
}

func (s *Store) InsertTask(task Task) error {
	_, err := s.db.Exec(`
INSERT INTO tasks (
  id, kind, status, created_at, updated_at, prompt, input_image, output_path,
  width, height, steps, seed, timeout_seconds, log_path
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
		task.ID, task.Kind, int(task.Status), task.CreatedAt, task.UpdatedAt, task.Prompt, task.InputImage,
		task.OutputPath, task.Width, task.Height, task.Steps, task.Seed, task.TimeoutSeconds, task.LogPath,
	)
	return err
}

func (s *Store) GetTask(id string) (Task, error) {
	row := s.db.QueryRow(`
SELECT id, kind, status, created_at, updated_at, started_at, finished_at, prompt,
       input_image, output_path, width, height, steps, seed, timeout_seconds,
       pid, return_code, log_path, error
FROM tasks WHERE id = ?`, id)
	return scanTask(row)
}

func (s *Store) ListTasks(limit int) ([]Task, error) {
	if limit <= 0 || limit > 100 {
		limit = 30
	}
	rows, err := s.db.Query(`
SELECT id, kind, status, created_at, updated_at, started_at, finished_at, prompt,
       input_image, output_path, width, height, steps, seed, timeout_seconds,
       pid, return_code, log_path, error
FROM tasks ORDER BY created_at DESC LIMIT ?`, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []Task
	for rows.Next() {
		task, err := scanTask(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, task)
	}
	return out, rows.Err()
}

func (s *Store) NextQueuedTask() (Task, error) {
	row := s.db.QueryRow(`
SELECT id, kind, status, created_at, updated_at, started_at, finished_at, prompt,
       input_image, output_path, width, height, steps, seed, timeout_seconds,
       pid, return_code, log_path, error
FROM tasks WHERE status = ? ORDER BY created_at LIMIT 1`, int(TaskQueued))
	return scanTask(row)
}

func (s *Store) MarkRunning(id string, pid int) error {
	now := nowText()
	_, err := s.db.Exec(`UPDATE tasks SET status = ?, started_at = ?, updated_at = ?, pid = ? WHERE id = ? AND status = ?`,
		int(TaskRunning), now, now, pid, id, int(TaskQueued))
	return err
}

func (s *Store) Finish(id string, status TaskStatus, returnCode int, errText string) error {
	now := nowText()
	_, err := s.db.Exec(`UPDATE tasks SET status = ?, finished_at = ?, updated_at = ?, return_code = ?, error = ? WHERE id = ?`,
		int(status), now, now, returnCode, errText, id)
	return err
}

func nowText() string {
	return time.Now().UTC().Format(time.RFC3339)
}

type rowScanner interface {
	Scan(dest ...any) error
}

func scanTask(row rowScanner) (Task, error) {
	var task Task
	var status int
	err := row.Scan(
		&task.ID, &task.Kind, &status, &task.CreatedAt, &task.UpdatedAt, &task.StartedAt, &task.FinishedAt,
		&task.Prompt, &task.InputImage, &task.OutputPath, &task.Width, &task.Height, &task.Steps, &task.Seed,
		&task.TimeoutSeconds, &task.PID, &task.ReturnCode, &task.LogPath, &task.Error,
	)
	if errors.Is(err, sql.ErrNoRows) {
		return Task{}, err
	}
	task.Status = TaskStatus(status)
	return task, err
}
