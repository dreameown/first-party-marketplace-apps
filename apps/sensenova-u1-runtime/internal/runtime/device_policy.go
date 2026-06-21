package runtime

type DevicePolicy int

const (
	DevicePolicyGPUOnly DevicePolicy = 1
)

type executionProfile struct {
	Device string
	DType  string
}

func (r *Runner) executionProfiles(task Task) []executionProfile {
	switch DevicePolicy(r.cfg.DevicePolicy) {
	case DevicePolicyGPUOnly:
		return []executionProfile{{Device: r.cfg.GPUDevice, DType: r.cfg.GPUDType}}
	}
	return nil
}
