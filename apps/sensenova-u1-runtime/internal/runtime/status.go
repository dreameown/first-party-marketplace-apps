package runtime

type TaskStatus int

const (
	TaskQueued TaskStatus = iota
	TaskRunning
	TaskSucceeded
	TaskFailed
	TaskTimeout
	TaskCancelled
)

type ModelStatus int

const (
	ModelMissing ModelStatus = iota
	ModelDownloading
	ModelVerifying
	ModelReady
	ModelFailed
	ModelDisabled
)

type FileRole int

const (
	FileRoleGGUF FileRole = iota + 1
	FileRoleBaseModel
	FileRoleRuntimeSource
)

const (
	APIErrorModelNotReady = 1001
	APIErrorBadRequest    = 1002
	APIErrorTaskNotFound  = 1003
	APIErrorRuntime       = 1004
)
