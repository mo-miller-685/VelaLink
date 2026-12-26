//go:build openharmony && with_gvisor

package sing_tun

import (
	"context"
	"io"
	"os"
	"sync"
	"sync/atomic"

	"github.com/metacubex/gvisor/pkg/buffer"
	"github.com/metacubex/gvisor/pkg/tcpip"
	"github.com/metacubex/gvisor/pkg/tcpip/header"
	"github.com/metacubex/gvisor/pkg/tcpip/link/channel"
	"github.com/metacubex/gvisor/pkg/tcpip/stack"
	tun "github.com/metacubex/sing-tun"
	"golang.org/x/sys/unix"
)

// The VPN service owns the interface and permits packet I/O on its descriptor.
// Use a channel endpoint because gVisor's Linux FD endpoint probes descriptor
// metadata with Fstat, which HarmonyOS denies for this descriptor.
type harmonyTun struct {
	fd       int
	mtu      uint32
	ctx      context.Context
	cancel   context.CancelFunc
	endpoint *channel.Endpoint
	workers  sync.WaitGroup
	fileMu   sync.RWMutex
	close    sync.Once
	err      error
	in       atomic.Int64
	out      atomic.Int64
}

var _ tun.GVisorTun = (*harmonyTun)(nil)

func tunNew(options tun.Options) (tun.Tun, error) {
	if options.FileDescriptor <= 0 {
		return nil, os.ErrInvalid
	}
	fd, err := unix.FcntlInt(uintptr(options.FileDescriptor), unix.F_DUPFD_CLOEXEC, 0)
	if err != nil {
		return nil, err
	}
	if err := unix.SetNonblock(fd, true); err != nil {
		_ = unix.Close(fd)
		return nil, err
	}
	ctx, cancel := context.WithCancel(context.Background())
	return &harmonyTun{fd: fd, mtu: options.MTU, ctx: ctx, cancel: cancel}, nil
}

func (t *harmonyTun) NewEndpoint() (stack.LinkEndpoint, stack.NICOptions, error) {
	t.endpoint = channel.New(256, t.mtu, "")
	t.workers.Add(2)
	go t.receive()
	go t.send()
	return t.endpoint, stack.NICOptions{}, nil
}

func (t *harmonyTun) receive() {
	defer t.workers.Done()
	data := make([]byte, t.mtu)
	for {
		n, err := t.Read(data)
		if err != nil {
			return
		}
		if n == 0 {
			return
		}
		var protocol tcpip.NetworkProtocolNumber
		switch data[0] >> 4 {
		case 4:
			protocol = header.IPv4ProtocolNumber
		case 6:
			protocol = header.IPv6ProtocolNumber
		default:
			continue
		}
		packet := stack.NewPacketBuffer(stack.PacketBufferOptions{Payload: buffer.MakeWithData(data[:n])})
		t.in.Add(1)
		t.endpoint.InjectInbound(protocol, packet)
		packet.DecRef()
	}
}

func (t *harmonyTun) send() {
	defer t.workers.Done()
	for t.ctx.Err() == nil {
		packet := t.endpoint.ReadContext(t.ctx)
		if packet == nil {
			return
		}
		_, err := t.WritePacket(packet)
		packet.DecRef()
		if err != nil {
			return
		}
	}
}

func (t *harmonyTun) Read(p []byte) (int, error) {
	return t.packetIO(p, unix.POLLIN, unix.Read)
}

func (t *harmonyTun) Write(p []byte) (int, error) {
	n, err := t.packetIO(p, unix.POLLOUT, unix.Write)
	if err == nil && n != len(p) {
		err = io.ErrShortWrite
	}
	if err == nil {
		t.out.Add(1)
	}
	return n, err
}

func (t *harmonyTun) WritePacket(packet *stack.PacketBuffer) (int, error) {
	view := packet.ToView()
	defer view.Release()
	return t.Write(view.AsSlice())
}

func (t *harmonyTun) packetIO(p []byte, on int16, operation func(int, []byte) (int, error)) (int, error) {
	t.fileMu.RLock()
	defer t.fileMu.RUnlock()
	poll := []unix.PollFd{{Fd: int32(t.fd), Events: on}}
	for t.ctx.Err() == nil {
		n, err := operation(t.fd, p)
		switch err {
		case unix.EINTR:
			continue
		case unix.EAGAIN:
			if _, err := unix.Poll(poll, 150); err != nil && err != unix.EINTR {
				return 0, err
			}
			if poll[0].Revents&(unix.POLLERR|unix.POLLHUP|unix.POLLNVAL) != 0 {
				return 0, io.EOF
			}
		default:
			return n, err
		}
	}
	return 0, os.ErrClosed
}

// HarmonyPacketCounts reports packets read from and written to the system VPN.
func (l *Listener) HarmonyPacketCounts() (received, sent int64) {
	if t, ok := l.tunIf.(*harmonyTun); ok {
		return t.in.Load(), t.out.Load()
	}
	return 0, 0
}

func (t *harmonyTun) Close() error {
	t.close.Do(func() {
		t.cancel()
		t.workers.Wait()
		if t.endpoint != nil {
			t.endpoint.Close()
		}
		t.fileMu.Lock()
		defer t.fileMu.Unlock()
		t.err = unix.Close(t.fd)
	})
	return t.err
}
