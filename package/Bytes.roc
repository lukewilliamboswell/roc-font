## Read big-endian fields at byte offsets. Missing bytes read as zero.
## Callers must check the whole field with `fits` before using its value.
Bytes :: {}.{

	u8 : List(U8), U64 -> U64
	u8 = |bytes, at| (bytes.get(at) ?? 0).to_u64()

	u16 : List(U8), U64 -> U64
	u16 = |bytes, at| Bytes.u8(bytes, at) * 256 + Bytes.u8(bytes, at + 1)

	i16 : List(U8), U64 -> I64
	i16 = |bytes, at| {
		v = Bytes.u16(bytes, at).to_i64_wrap()
		if (v >= 32768) v - 65536 else v
	}

	u32 : List(U8), U64 -> U64
	u32 = |bytes, at| Bytes.u16(bytes, at) * 65536 + Bytes.u16(bytes, at + 2)

	## Whether `len` bytes from `start` lie inside data of `size` bytes.
	fits : U64, U64, U64 -> Bool
	fits = |start, len, size| start <= size and len <= size - start

	## The bytes from `start` to the end, without copying them.
	rest : List(U8), U64 -> List(U8)
	rest = |bytes, start| if (start >= bytes.len()) [] else bytes.sublist({ start, len: bytes.len() - start })
}

## An empty span can end at the boundary. Adding the length first would
## wrap when the start is already at the largest offset.
expect {
	last = 0xFFFFFFFFFFFFFFFF.U64
	Bytes.fits(last, 0, last) and !Bytes.fits(last, 1, last) and !Bytes.fits(last, 0, last - 1)
}

## Signed words change sign between 0x7FFF and 0x8000.
expect {
	bytes = [0x7F.U8, 0xFF, 0x80, 0]
	[Bytes.i16(bytes, 0), Bytes.i16(bytes, 2)] == [32767, -32768]
}
