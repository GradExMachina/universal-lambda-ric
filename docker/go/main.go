package main

import (
	"context"
	"errors"
	"io"
	"strings"

	"github.com/aws/aws-lambda-go/lambda"
	"github.com/aws/aws-lambda-go/lambdacontext"
)

func handler(ctx context.Context, e map[string]string) (any, error) {
	if e["value"] == "fail" {
		return nil, errors.New("fixture failure")
	}
	if e["value"] == "stream" {
		piece := strings.Repeat("a", 65536)
		readers := make([]io.Reader, 128)
		for i := range readers {
			readers[i] = strings.NewReader(piece)
		}
		return io.MultiReader(readers...), nil
	}
	meta, _ := lambdacontext.FromContext(ctx)
	return map[string]any{"id": meta.AwsRequestID, "n": len(e["value"])}, nil
}

func main() { lambda.Start(handler) }
