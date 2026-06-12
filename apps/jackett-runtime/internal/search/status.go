package search

import (
	"context"
	"errors"
	"strings"

	"nas-jackett-runtime/internal/jackettapi"
)

const (
	RuntimeStatusUnknown  = 0
	RuntimeStatusReady    = 1
	RuntimeStatusStarting = 2
	RuntimeStatusError    = 3
)

const (
	CapabilityStatusUnknown       = 0
	CapabilityStatusAvailable     = 1
	CapabilityStatusNotConfigured = 2
	CapabilityStatusUnavailable   = 3
)

const (
	CapabilityReasonNone                  = 0
	CapabilityReasonRuntimeUnavailable    = 1
	CapabilityReasonEndpointUnreachable   = 2
	CapabilityReasonAuthInvalid           = 3
	CapabilityReasonNoConfiguredResources = 4
	CapabilityReasonDependencyMissing     = 5
	CapabilityReasonHealthCheckFailed     = 6
)

type Status struct {
	RuntimeStatus           int    `json:"runtimeStatus"`
	CapabilityStatus        int    `json:"capabilityStatus"`
	ReasonCode              int    `json:"reasonCode"`
	ConfiguredResourceCount int    `json:"configuredResourceCount"`
	TotalResourceCount      int    `json:"totalResourceCount"`
	Service                 string `json:"service,omitempty"`
	Indexer                 string `json:"indexer,omitempty"`
	Limit                   int    `json:"limit,omitempty"`
}

func (s *Service) Status(ctx context.Context) Status {
	status := Status{
		RuntimeStatus:    RuntimeStatusReady,
		CapabilityStatus: CapabilityStatusUnavailable,
		ReasonCode:       CapabilityReasonHealthCheckFailed,
		Indexer:          s.cfg.IndexerID,
		Limit:            s.cfg.SearchLimit,
	}
	response, err := s.client.Search(ctx, s.cfg.IndexerID, "nexusgen-health-probe")
	if err != nil {
		status.RuntimeStatus = RuntimeStatusError
		status.ReasonCode = reasonCodeForStatusError(err)
		return status
	}

	status.TotalResourceCount = len(response.Indexers)
	status.ConfiguredResourceCount = configuredIndexerCount(response.Indexers)

	if status.ConfiguredResourceCount > 0 {
		status.CapabilityStatus = CapabilityStatusAvailable
		status.ReasonCode = CapabilityReasonNone
		return status
	}
	status.CapabilityStatus = CapabilityStatusNotConfigured
	status.ReasonCode = CapabilityReasonNoConfiguredResources
	return status
}

func configuredIndexerCount(indexers []jackettapi.SearchIndexer) int {
	count := 0
	seen := map[string]bool{}
	for _, indexer := range indexers {
		id := strings.TrimSpace(indexer.ID)
		if id == "" {
			id = strings.TrimSpace(indexer.Name)
		}
		if id == "" || seen[id] {
			continue
		}
		seen[id] = true
		count++
	}
	return count
}

func reasonCodeForStatusError(err error) int {
	var statusErr jackettapi.HTTPStatusError
	if errors.As(err, &statusErr) {
		if statusErr.StatusCode == 302 || statusErr.StatusCode == 401 || statusErr.StatusCode == 403 {
			return CapabilityReasonAuthInvalid
		}
	}
	return CapabilityReasonEndpointUnreachable
}
