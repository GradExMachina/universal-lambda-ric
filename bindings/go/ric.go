// SPDX-License-Identifier: Apache-2.0
// Package ric binds the blocking fadews Runtime API transport.
package ric

/*
#cgo CFLAGS: -I${SRCDIR}/../../include
#cgo LDFLAGS: ${SRCDIR}/../../target/release/libfadews_ric_ffi.a
#include "fadews_ric.h"
*/
import "C"

import (
	"fmt"
	"strings"
	"sync"
	"unsafe"
)

type Field int

const (
	Deadline Field = iota
	RequestID
	Trace
	ARN
	Context
	Identity
	Tenant
	ContentType
	InvocationID
)

type Event struct {
	Header     [C.RIC_FIELD_COUNT]string
	DeadlineMS uint64
	Body       []byte
}
type Reply struct{ RequestID, InvocationID, ContentType string }

func (e Event) Reply() Reply {
	return Reply{e.Header[RequestID], e.Header[InvocationID], "application/json"}
}

// A Client serializes exchanges. Use distinct clients for concurrent polls.
// Call Close when done. Do not copy a Client or Stream.
type Client struct {
	mu sync.Mutex
	p  *C.RicSession
}
type Stream struct {
	mu sync.Mutex
	p  *C.RicStream
}

func status(n C.int) error {
	if n == 0 {
		return nil
	}
	return fmt.Errorf("Runtime API error %d", n)
}
func valid(items ...string) bool {
	for _, v := range items {
		if strings.IndexByte(v, 0) >= 0 {
			return false
		}
	}
	return true
}

// cgo pins byte slices for the duration of a call. Rust does not retain
// pointers to caller data.
func data(b []byte) *C.char { return (*C.char)(unsafe.Pointer(unsafe.SliceData(b))) }
func text(s string) *C.char { return data(append([]byte(s), 0)) }

func New(endpoint, agent string) (*Client, error) {
	if !valid(endpoint, agent) {
		return nil, status(C.RIC_INPUT)
	}
	pool := C.ric_init(text(endpoint), text(agent))
	if pool == nil {
		return nil, status(C.RIC_INPUT)
	}
	defer C.ric_free(pool)
	return &Client{p: C.ric_acquire(pool)}, nil
}
func (c *Client) Close() {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.p != nil {
		C.ric_release(nil, c.p, false)
		c.p = nil
	}
}
func (c *Client) Next() (Event, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	var e Event
	if c.p == nil {
		return e, status(C.RIC_STATE)
	}
	var wire C.RicEvent
	if err := status(C.ric_next(c.p, &wire, true)); err != nil {
		return e, err
	}
	e.DeadlineMS = uint64(wire.deadline)
	for i, sp := range wire.fields {
		e.Header[i] = C.GoStringN(sp.data, C.int(sp.len))
	}
	n := int(wire.prefix.len)
	e.Body = make([]byte, n+int(wire.remaining))
	copy(e.Body, unsafe.Slice((*byte)(unsafe.Pointer(wire.prefix.data)), n))
	if wire.remaining != 0 {
		if err := status(C.ric_tail(c.p, data(e.Body[n:]), wire.remaining)); err != nil {
			return Event{}, err
		}
	}
	return e, nil
}
func (c *Client) post(r Reply, body []byte, xray, kind *C.char) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.p == nil {
		return status(C.RIC_STATE)
	}
	if !valid(r.RequestID, r.InvocationID, r.ContentType) {
		return status(C.RIC_INPUT)
	}
	return status(C.ric_post(c.p, text(r.RequestID), data(body), C.size_t(len(body)), text(r.ContentType), text(r.InvocationID), xray, kind))
}
func (c *Client) Respond(r Reply, body []byte) error { return c.post(r, body, nil, nil) }
func (c *Client) InvocationError(r Reply, body []byte, kind, xray string) error {
	if !valid(kind, xray) {
		return status(C.RIC_INPUT)
	}
	r.ContentType = "application/json"
	return c.post(r, body, text(xray), text(kind))
}
func (c *Client) RestoreNext() error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.p == nil {
		return status(C.RIC_STATE)
	}
	return status(C.ric_restore_next(c.p))
}
func (c *Client) lifecycle(restore bool, kind string, body []byte) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.p == nil {
		return status(C.RIC_STATE)
	}
	if !valid(kind) {
		return status(C.RIC_INPUT)
	}
	return status(C.ric_lifecycle_error(c.p, C.bool(restore), text(kind), data(body), C.size_t(len(body))))
}
func (c *Client) InitError(kind string, body []byte) error    { return c.lifecycle(false, kind, body) }
func (c *Client) RestoreError(kind string, body []byte) error { return c.lifecycle(true, kind, body) }

func (c *Client) Stream(r Reply) (*Stream, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.p == nil {
		return nil, status(C.RIC_STATE)
	}
	if !valid(r.RequestID, r.InvocationID, r.ContentType) {
		return nil, status(C.RIC_INPUT)
	}
	var p *C.RicStream
	if err := status(C.ric_stream_open(c.p, text(r.RequestID), text(r.ContentType), text(r.InvocationID), &p)); err != nil {
		return nil, err
	}
	return &Stream{p: p}, nil
}

func (s *Stream) Write(b []byte) (int, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.p == nil {
		return 0, status(C.RIC_STATE)
	}
	if err := status(C.ric_stream_write(s.p, data(b), C.size_t(len(b)))); err != nil {
		return 0, err
	}
	return len(b), nil
}
func (s *Stream) finish(kind *C.char, body []byte) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.p == nil {
		return status(C.RIC_STATE)
	}
	ptr := s.p
	s.p = nil
	return status(C.ric_stream_finish(ptr, kind, data(body), C.size_t(len(body))))
}
func (s *Stream) Close() error { return s.finish(nil, nil) }
func (s *Stream) Fail(kind string, body []byte) error {
	if !valid(kind) {
		return status(C.RIC_INPUT)
	}
	return s.finish(text(kind), body)
}

// Abort can safely be deferred even if Close or Fail will consume the stream.
func (s *Stream) Abort() {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.p != nil {
		C.ric_stream_abort(s.p)
		s.p = nil
	}
}
