package mcp

type Policy struct {
	allowed map[string]struct{}
}

func NewPolicy(toolNames []string) Policy {
	allowed := make(map[string]struct{}, len(toolNames))
	for _, toolName := range toolNames {
		allowed[toolName] = struct{}{}
	}
	return Policy{allowed: allowed}
}

func (p Policy) Allows(toolName string) bool {
	_, ok := p.allowed[toolName]
	return ok
}

func (p Policy) FilterTools(tools []Tool) []Tool {
	filtered := make([]Tool, 0, len(tools))
	for _, tool := range tools {
		if p.Allows(tool.Name) {
			filtered = append(filtered, tool)
		}
	}
	return filtered
}
