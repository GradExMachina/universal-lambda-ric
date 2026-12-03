package ric

import (
	"io"
	"os"
)

// SnapStart runs before the first poll. Return any failure to the bootstrap.
func (c *Client) SnapStart(before func() error, after func([32]byte) error) error {
	if os.Getenv("AWS_LAMBDA_INITIALIZATION_TYPE") != "snap-start" {
		return nil
	}
	if err := before(); err != nil {
		if report := c.InitError("Runtime.BeforeSnapshotError", []byte(`{"errorMessage":"Before snapshot failed"}`)); report != nil {
			return report
		}
		return err
	}
	if err := c.RestoreNext(); err != nil {
		return err
	}
	var seed [32]byte
	f, err := os.Open("/dev/urandom")
	if err == nil {
		_, err = io.ReadFull(f, seed[:])
		f.Close()
	}
	if err == nil {
		err = after(seed)
	}
	if err != nil {
		if report := c.RestoreError("Runtime.AfterRestoreError", []byte(`{"errorMessage":"After restore failed"}`)); report != nil {
			return report
		}
	}
	return err
}
