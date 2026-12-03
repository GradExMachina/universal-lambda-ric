package main

import (
	"context"
	"encoding/json"
	"github.com/aws/aws-lambda-go/lambda"
	"strconv"
)

type handler struct{}

func (handler) Invoke(_ context.Context, data []byte) ([]byte, error) {
	var d any
	if err := json.Unmarshal(data, &d); err != nil {
		return nil, err
	}
	ops := d.(map[string]any)["InitialExecutionState"].(map[string]any)["Operations"].([]any)
	n := len(ops)
	for _, op := range ops {
		if step, ok := op.(map[string]any)["StepDetails"]; ok {
			n += len(step.(map[string]any)["Result"].(string))
		}
	}
	return []byte(strconv.Itoa(n)), nil
}
func main() { lambda.StartHandler(handler{}) }
