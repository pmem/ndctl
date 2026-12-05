#!/bin/bash
# SPDX-License-Identifier: GPL-2.0

set -eu

: "${CXL:?CXL must name the cxl executable}"

# A nonexistent device keeps this parser test independent of CXL hardware.
memdev=no-such-cxl-memdev

for command in inject-media-poison clear-media-poison; do
	for address in "" " " garbage 0x 0x600junk 1536junk 08 -64 " -64" \
		18446744073709551616 0x10000000000000000; do
		if output=$("$CXL" "$command" "$memdev" --address="$address" 2>&1); then
			echo "$command accepted invalid address '$address'"
			exit 1
		fi
		if [[ "$output" != *"invalid address:"* ]]; then
			echo "$command did not reject '$address' before device lookup:"
			echo "$output"
			exit 1
		fi
	done

	for address in 0 0x0 1536 0x600 0X600 0100 \
		18446744073709551615 0xffffffffffffffff +64 " 64" " 0x40"; do
		if output=$("$CXL" "$command" "$memdev" --address="$address" 2>&1); then
			echo "$command found nonexistent device '$memdev'"
			exit 1
		fi
		if [[ "$output" != *"Memdev \"$memdev\" not found"* ]]; then
			echo "$command did not accept valid address '$address':"
			echo "$output"
			exit 1
		fi
	done
done
