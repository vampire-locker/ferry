// Adapted from OpenMTP (MIT). See ThirdPartyNotices/OpenMTP-MIT.txt.
// Package directory implements read-only, non-recursive MTP directory listing.
package directory

import (
	"encoding/binary"
	"fmt"
	"io"
	"unicode/utf16"
)

const (
	propertyFormat   uint16 = 0xdc02
	propertySize     uint16 = 0xdc04
	propertyName     uint16 = 0xdc07
	propertyModified uint16 = 0xdc09
	propertyParent   uint16 = 0xdc0b
)

type propertyValue struct {
	number uint64
	text   string
}

type propertyList struct {
	property uint16
	values   map[uint32]propertyValue
	handles  []uint32
}

type byteSlicer interface {
	Bytes() []byte
}

// Decode is called by mtp.GetData only after a complete, successful transaction.
// A specific-property request has one value per object, not an arbitrary list
// of properties. Reject mismatched/truncated replies instead of showing partial data.
// Uses direct little-endian slice decoding (zero binary.Read reflection) and a
// stack-allocated ASCII fast path for filenames and timestamps.
func (p *propertyList) Decode(r io.Reader) (err error) {
	defer func() {
		if err != nil {
			err = fmt.Errorf("%w: %v", ErrUnsupported, err)
		}
	}()
	var raw []byte
	if slicer, ok := r.(byteSlicer); ok {
		raw = slicer.Bytes()
	} else {
		raw, err = io.ReadAll(r)
		if err != nil {
			return err
		}
	}
	if len(raw) < 4 {
		return io.ErrUnexpectedEOF
	}
	count := binary.LittleEndian.Uint32(raw[0:4])
	if count > 2000000 {
		return fmt.Errorf("MTP property count exceeds directory limit: %d", count)
	}
	off := 4
	p.values = make(map[uint32]propertyValue, count)
	p.handles = make([]uint32, 0, count)
	var asciiBuf [256]byte
	var utf16Buf [256]uint16
	for i := uint32(0); i < count; i++ {
		if off+8 > len(raw) {
			return io.ErrUnexpectedEOF
		}
		handle := binary.LittleEndian.Uint32(raw[off : off+4])
		prop := binary.LittleEndian.Uint16(raw[off+4 : off+6])
		typ := binary.LittleEndian.Uint16(raw[off+6 : off+8])
		off += 8
		if prop != p.property {
			return fmt.Errorf("unexpected MTP property %x, want %x", prop, p.property)
		}
		if _, exists := p.values[handle]; exists {
			return fmt.Errorf("duplicate MTP property for object %d", handle)
		}
		var value propertyValue
		switch p.property {
		case propertyName, propertyModified:
			if typ != 0xffff {
				return fmt.Errorf("invalid string property type %x", typ)
			}
			text, nextOff, err := decodeMTPString(raw, off, &asciiBuf, &utf16Buf)
			if err != nil {
				return err
			}
			off = nextOff
			value.text = text
		case propertyFormat:
			if typ != 4 {
				return fmt.Errorf("invalid format property type %x", typ)
			}
			if off+2 > len(raw) {
				return io.ErrUnexpectedEOF
			}
			value.number = uint64(binary.LittleEndian.Uint16(raw[off : off+2]))
			off += 2
		case propertyParent:
			if typ != 6 {
				return fmt.Errorf("invalid parent property type %x", typ)
			}
			if off+4 > len(raw) {
				return io.ErrUnexpectedEOF
			}
			value.number = uint64(binary.LittleEndian.Uint32(raw[off : off+4]))
			off += 4
		case propertySize:
			if typ != 8 {
				return fmt.Errorf("invalid size property type %x", typ)
			}
			if off+8 > len(raw) {
				return io.ErrUnexpectedEOF
			}
			value.number = binary.LittleEndian.Uint64(raw[off : off+8])
			off += 8
		default:
			return fmt.Errorf("unrequested property %x", p.property)
		}
		p.values[handle] = value
		p.handles = append(p.handles, handle)
	}
	if off != len(raw) {
		return fmt.Errorf("unexpected trailing property data")
	}
	return nil
}

func decodeMTPString(raw []byte, off int, asciiBuf *[256]byte, utf16Buf *[256]uint16) (string, int, error) {
	if off >= len(raw) {
		return "", off, io.ErrUnexpectedEOF
	}
	length := int(raw[off])
	off++
	if length == 0 {
		return "", off, nil
	}
	byteLen := length * 2
	if off+byteLen > len(raw) {
		return "", off, io.ErrUnexpectedEOF
	}
	end := off + byteLen
	if raw[end-2] != 0 || raw[end-1] != 0 {
		return "", off, fmt.Errorf("unterminated MTP string")
	}
	charCount := length - 1
	if charCount == 0 {
		return "", end, nil
	}
	// Fast path: 99%+ of camera filenames and ISO timestamps are pure ASCII.
	isASCII := true
	for i := 0; i < charCount; i++ {
		lo := raw[off+i*2]
		hi := raw[off+i*2+1]
		if hi != 0 || lo >= 0x80 {
			isASCII = false
			break
		}
		asciiBuf[i] = lo
	}
	if isASCII {
		return string(asciiBuf[:charCount]), end, nil
	}
	for i := 0; i < charCount; i++ {
		utf16Buf[i] = binary.LittleEndian.Uint16(raw[off+i*2 : off+i*2+2])
	}
	return string(utf16.Decode(utf16Buf[:charCount])), end, nil
}
