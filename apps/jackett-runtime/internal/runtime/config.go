package runtime

import "nas-jackett-runtime/internal/appconfig"

type Config = appconfig.Config

func LoadConfig(path string) (Config, error) {
	return appconfig.Load(path)
}
