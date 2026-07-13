package workflow

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
)

var (
	ErrWorkflowNotFound = errors.New("workflow not found")
	ErrInvalidInput     = errors.New("invalid workflow input")
)

type RunRequest struct {
	WorkflowID string          `json:"workflowId"`
	Input      json.RawMessage `json:"input"`
}

type RunResult struct {
	Accepted bool `json:"accepted"`
}

type Invoker interface {
	Invoke(context.Context, Definition, json.RawMessage) (RunResult, error)
}

type Service struct {
	registry *Registry
	invoker  Invoker
}

func NewService(registry *Registry, invoker Invoker) *Service {
	return &Service{registry: registry, invoker: invoker}
}

func (s *Service) List(_ context.Context) ([]Definition, error) {
	return s.registry.List(), nil
}

func (s *Service) Run(ctx context.Context, request RunRequest) (RunResult, error) {
	definition, ok := s.registry.Get(request.WorkflowID)
	if !ok {
		return RunResult{}, ErrWorkflowNotFound
	}
	if err := validateInput(definition.InputSchema, request.Input); err != nil {
		return RunResult{}, fmt.Errorf("%w: %v", ErrInvalidInput, err)
	}
	return s.invoker.Invoke(ctx, definition, request.Input)
}

type schemaDefinition struct {
	Type       string                    `json:"type"`
	Properties map[string]schemaProperty `json:"properties"`
	Required   []string                  `json:"required"`
}

type schemaProperty struct {
	Type string `json:"type"`
}

func validateInput(schemaRaw, inputRaw json.RawMessage) error {
	var schema schemaDefinition
	if err := json.Unmarshal(schemaRaw, &schema); err != nil {
		return err
	}
	var input map[string]json.RawMessage
	if err := json.Unmarshal(inputRaw, &input); err != nil || input == nil {
		return errors.New("input must be an object")
	}
	for _, name := range schema.Required {
		if _, ok := input[name]; !ok {
			return fmt.Errorf("missing required property %q", name)
		}
	}
	for name, value := range input {
		property, ok := schema.Properties[name]
		if !ok {
			continue
		}
		if !matchesType(value, property.Type) {
			return fmt.Errorf("property %q must be %s", name, property.Type)
		}
	}
	return nil
}

func matchesType(value json.RawMessage, expected string) bool {
	switch expected {
	case "string":
		var target string
		return json.Unmarshal(value, &target) == nil
	case "boolean":
		var target bool
		return json.Unmarshal(value, &target) == nil
	case "number":
		var target float64
		return json.Unmarshal(value, &target) == nil
	case "integer":
		var target int64
		return json.Unmarshal(value, &target) == nil
	default:
		return false
	}
}
