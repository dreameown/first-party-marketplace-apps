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

type ModelFormat int

const (
	ModelFormatUnknown ModelFormat = iota
	ModelFormatDirect
	ModelFormatGGUF
)

type CapabilityRuntimeStatus int

const (
	CapabilityRuntimeUnknown CapabilityRuntimeStatus = iota
	CapabilityRuntimeReady
	CapabilityRuntimeStarting
	CapabilityRuntimeError
)

type CapabilityStatus int

const (
	CapabilityStatusUnknown CapabilityStatus = iota
	CapabilityStatusAvailable
	CapabilityStatusNotConfigured
	CapabilityStatusUnavailable
)

type CapabilityReasonCode int

const (
	CapabilityReasonNone CapabilityReasonCode = iota
	CapabilityReasonRuntimeUnavailable
	CapabilityReasonEndpointUnreachable
	CapabilityReasonAuthInvalid
	CapabilityReasonNoConfiguredResources
	CapabilityReasonDependencyMissing
	CapabilityReasonHealthCheckFailed
)

const (
	APIErrorModelNotReady = 1001
	APIErrorBadRequest    = 1002
	APIErrorTaskNotFound  = 1003
	APIErrorRuntime       = 1004
)
