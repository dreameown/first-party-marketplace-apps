package workflow

import (
	"encoding/json"
	"errors"
	"strings"
	"sync"
)

var ErrInvalidDefinition = errors.New("invalid workflow definition")

type Definition struct {
	ID          string          `json:"id"`
	Name        string          `json:"name"`
	Description string          `json:"description,omitempty"`
	InputSchema json.RawMessage `json:"inputSchema"`
	Risk        int             `json:"risk"`
	Endpoint    string          `json:"endpoint"`
}

type Registry struct {
	mu      sync.RWMutex
	entries map[string]Definition
}

func NewRegistry() *Registry {
	return &Registry{entries: make(map[string]Definition)}
}

func (r *Registry) Upsert(definition Definition) error {
	definition.ID = strings.TrimSpace(definition.ID)
	definition.Name = strings.TrimSpace(definition.Name)
	if definition.ID == "" || definition.Name == "" || !validSchema(definition.InputSchema) {
		return ErrInvalidDefinition
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	r.entries[definition.ID] = definition
	return nil
}

func (r *Registry) Get(id string) (Definition, bool) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	definition, ok := r.entries[id]
	return definition, ok
}

func (r *Registry) List() []Definition {
	r.mu.RLock()
	defer r.mu.RUnlock()
	definitions := make([]Definition, 0, len(r.entries))
	for _, definition := range r.entries {
		definitions = append(definitions, definition)
	}
	return definitions
}

func (r *Registry) Remove(id string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	delete(r.entries, id)
}

func validSchema(raw json.RawMessage) bool {
	var schema schemaDefinition
	if err := json.Unmarshal(raw, &schema); err != nil {
		return false
	}
	if schema.Type != "object" {
		return false
	}
	for _, property := range schema.Properties {
		if property.Type != "string" && property.Type != "number" && property.Type != "integer" && property.Type != "boolean" {
			return false
		}
	}
	return true
}
