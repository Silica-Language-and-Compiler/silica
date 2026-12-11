# Cryptography in Silica

This page lists every cryptographic algorithm, protocol, key, token and certificate that Silica
uses, as of the commit it is in: the compiler, its runtimes, the standard library, the examples
and the build tooling. It is the readable view of the cryptographic bill of materials (CBOM),
[`cbom.cdx.json`](cbom.cdx.json) (CycloneDX 1.6).

- **Facts only.** Whether each item meets a given standard is kept in
  [PQC-Gap-Analysis](https://github.com/Silica-Language-and-Compiler/PQC-Gap-Analysis).
- **Keep it in step.** A change to any item below updates this page and `cbom.cdx.json` in the
  same commit. `python3 -I tools/check_cbom.py` checks that the two agree with each other and with the source.
- **Platforms.** "Applies to" is each item's `silica:platforms` in the CBOM: All, Build tooling (in no
  program), or targets of `silica.bom`; "the three hosts" are `macos-applesilicon`, `linux-aarch64` and
  `linux-x86_64`. `python3 -I tools/split_bom.py --check` checks every item has one, and each release
  carries `cbom-<target>.cdx.json` and `silica-<target>.bom`, which hold only what applies to that target.

Silica implements no cryptographic algorithm itself. Its own cryptography is one builtin, `random_bytes`,
which takes bytes from each platform's random source. The rest is done by the Bluetooth and Wi-Fi stacks
the carriers reach, by OpenSSL in one example, and by the build tooling's checksums. The algorithms
programs build with these builtins are in extensions, such as PQC_encrypt, each with a CBOM of its own.

Builtins that support cryptography without being cryptography are not listed as components: the
constant-time builtins `con_time_eq`, `con_time_lt`, `con_time_select` and `con_time_buf_eq`, and
`con_time_fn` bodies (specification §3.4.1.3, §7.3.2, §22.3.5); `zeroize` (§22.3.4); and the clearing of
memory when it is claimed and when it is released. The runtimes' probes of the CPU's SHA and AES
features only report them; nothing in Silica uses those instructions.

## 1. Libraries

| Library | Applies to | Where it is used | Source |
|---|---|---|---|
| NimBLE | `ESP32-S3_raw` | ESP32-S3_raw, a program that uses Bluetooth: the Bluetooth LE host of the ESP-IDF guest image, which pairs and encrypts | `compiler/stdlib/ble/silica_ble_nimble.c`, `compiler/src/emitter/ESP32-S3_raw/board/guest/idf_app/sdkconfig.defaults` |
| Mbed TLS PSA Crypto | `ESP32-S3_raw` | ESP32-S3_raw, a program that uses Wi-Fi: initialised before the station starts; ESP-IDF's supplicant uses it | `compiler/stdlib/wifi/silica_sockets_lwip.c` |
| ESP-IDF Wi-Fi | `ESP32-S3_raw` | ESP32-S3_raw: the Wi-Fi station and its WPA supplicant, partly closed Espressif libraries | `compiler/stdlib/wifi/silica_sockets_lwip.c` |
| Core Bluetooth | `macos-applesilicon` | macOS: Bluetooth LE; macOS pairs and encrypts | `compiler/stdlib/ble/silica_ble.m` |
| BlueZ | `linux-aarch64`, `linux-x86_64` | Linux: Bluetooth LE through bluetoothd over D-Bus; bluetoothd and the kernel pair and encrypt | `compiler/stdlib/ble/silica_ble_bluez.c` |
| OpenSSL 3 | The three hosts | Only the mutual-TLS example | `examples/transport_pairs/ethernet_direct_mtls/net/silica_tls.c`, `make_cert.sh` |

None is vendored. NimBLE, Mbed TLS and the Wi-Fi libraries come from ESP-IDF 6.2 at `IDF_PATH` and are
linked only into an ESP32-S3 program that calls them.

## 2. Protocols

| Protocol | Applies to | Parameters | Where it is used | Source |
|---|---|---|---|---|
| Bluetooth LE Secure Connections | The three hosts, ESP32-S3_raw | Just Works pairing (no code), ECDH P-256, AES-CMAC, then AES-128-CCM link encryption; legacy pairing off on the ESP32-S3; no keys kept | The Bluetooth LE carriers on macOS, Linux and the ESP32-S3: the peripheral asks its central to pair and refuses writes and subscriptions until the link is encrypted (unless built with `SILICA_BLE_OPEN_LINK` for tests). Just Works keeps a passive listener out but does not prove who the peer is | `compiler/stdlib/ble/` |
| WPA2/WPA3-Personal | `ESP32-S3_raw` | Whichever the access point offers, negotiated by ESP-IDF's supplicant. No minimum is set: the threshold is ESP-IDF's zero value (open), so the station also joins an open access point of that name | ESP32-S3_raw: the Wi-Fi station of the sockets carrier | `compiler/stdlib/wifi/silica_sockets_lwip.c` |
| TLS 1.3 | The three hosts | At least TLS 1.3; OpenSSL 3's default cipher suites and key-exchange groups (the example sets neither); both ends present a certificate; no certificate authority; no session tickets | Only the mutual-TLS example | `examples/transport_pairs/ethernet_direct_mtls/net/silica_tls.c` |

The `:tcp` and `:udp` carriers, the serial carrier and the wire formats carry no cryptography: no
authentication, no encryption and no peer identity (see `compiler/stdlib/dangerous_tcp_carrier.silica`).

## 3. Algorithms

| Algorithm | Applies to | Parameters | Where it is used | Source |
|---|---|---|---|---|
| random_bytes | All | Specification §22.3.3. macOS: `getentropy`. Linux AArch64 and x86-64: the `getrandom` system call. STM32-L476RG_raw: the RNG peripheral, a hardware generator, with its seed and clock error flags checked. ESP32-S3_raw: `RNG_DATA_REG`, which has no health bit and is a hardware generator only while the radio or the SAR ADC entropy source is on. A failed source ends the actor with `(:explicit, :entropy_unavailable)`; no weak bytes are returned | Every program that asks for random bytes; the language's only random source | the five runtimes (CBOM evidence) |
| esp_fill_random | `ESP32-S3_raw` | `esp_random()` combined with `RNG_DATA_REG` | The ESP32-S3 radio spike only (`board/spike_r1`): bytes for Espressif's closed libraries. Not reached by the compiler's output | `compiler/src/emitter/ESP32-S3_raw/board/spike_r1/wifi_shim.c` |
| SHA-256 | All | FIPS 180-4, by `sha256sum` or `shasum -a 256` | The release checksums; and in build tooling, the keys of the unit cache and of CI's build cache, which nothing is verified against | `.github/workflows/compiler.yml`, `compiler/tools/unit_cache.sh`, `compiler/src/Makefile` |
| SHA-512 | The three hosts | FIPS 180-4 | Mutual-TLS example: the fingerprint of each peer certificate | `examples/transport_pairs/ethernet_direct_mtls/net/silica_tls.c` |
| Ed25519 | The three hosts | RFC 8032 | Mutual-TLS example: node keys, certificate self-signatures, handshake signatures | `examples/transport_pairs/ethernet_direct_mtls/net/silica_tls.c` |
| RAND_bytes | The three hosts | OpenSSL's generator | Mutual-TLS example: the 16-byte serial number of a node certificate | `examples/transport_pairs/ethernet_direct_mtls/net/silica_tls.c` |
| ECDH P-256 | The three hosts, ESP32-S3_raw | secp256r1 | Bluetooth LE Secure Connections pairing, by the Bluetooth stack | `compiler/stdlib/ble/` |
| AES-CMAC | The three hosts, ESP32-S3_raw | 128-bit key | Inside Bluetooth LE Secure Connections pairing (f4, f5, f6), by the Bluetooth stack | `compiler/stdlib/ble/` |
| AES-128-CCM | The three hosts, ESP32-S3_raw | 128-bit key | Bluetooth LE link encryption, by the Bluetooth controller | `compiler/stdlib/ble/` |

## 4. Keys, tokens and identities

Silica's own code keeps no key. A program's keys are its own, or its extensions'.

| Item | Applies to | Type and size | Kept by | Source |
|---|---|---|---|---|
| Wi-Fi passphrase | `ESP32-S3_raw` | Password | Compiled into an ESP32-S3 image that uses Wi-Fi, from `wifi_secret.h`, which the build script writes from a file kept out of git | `compiler/stdlib/wifi/silica_sockets_lwip.c` |
| Bluetooth LE link key | The three hosts, ESP32-S3_raw | Secret key, 128 bits | The Bluetooth stack, for one connection; never stored | `compiler/stdlib/ble/silica_ble_nimble.c` |
| Ed25519 node key | The three hosts | Private key | Mutual-TLS example: the operator's `~/.ssh/id_ed25519`, read where it lies; the seed is taken out in memory and never written | `examples/transport_pairs/ethernet_direct_mtls/net/silica_tls.c` |
| Ed25519 node public key | The three hosts | Public key | Mutual-TLS example: in the node certificate | `examples/transport_pairs/ethernet_direct_mtls/net/silica_tls.c` |
| Accepted peer fingerprints | The three hosts | SHA-512 digests | Mutual-TLS example: of the certificates in `~/.silica_mtls/peers/` | `examples/transport_pairs/ethernet_direct_mtls/net/silica_tls.c` |
| Release checksums | All | SHA-256 digests | `SHA256SUMS` on each GitHub release, one line for every other asset | `.github/workflows/compiler.yml` |
| Unit cache key | Build tooling | SHA-256 digests | The build's unit cache | `compiler/tools/unit_cache.sh` |

## 5. Certificates

| Certificate | Applies to | Format | Signed with | Source |
|---|---|---|---|---|
| Node certificate | The three hosts | X.509 v3, PEM, self-signed, CN the node's name, valid 3,652 days | Ed25519 | Mutual-TLS example: `make_cert.sh` makes `~/.silica_mtls/own.cert.pem` once |

## 6. Distribution

| Item | Cryptography | Source |
|---|---|---|
| Compilers, specification, `silica.bom` and this CBOM on each GitHub release (vX.Y.Z) | `SHA256SUMS`, the SHA-256 of every asset; no signature | `.github/workflows/compiler.yml` |
| macOS compiler and program binaries | The Apple linker's ad-hoc code signature, which Apple silicon requires to run a binary; it names no signer | macOS's linker |

## 7. Owners

| Surface | Owner |
|---|---|
| random_bytes and its five sources | Not yet named |
| Bluetooth LE and Wi-Fi carriers | Not yet named |
| Mutual-TLS example | Not yet named |
| Release integrity | Not yet named |
| This page and `cbom.cdx.json` | Not yet named |

## 8. Exposure and data lifetime

| Surface | Exposure | What it protects | Data lifetime | Harvest-now-decrypt-later |
|---|---|---|---|---|
| random_bytes | Internal | Every secret a program makes from it | As long as the program keeps what it made | Not applicable; it makes keys, it protects nothing itself |
| Bluetooth LE link | Radio | Carrier traffic between two devices | One connection | Yes: a recorded link can be decrypted by anyone who later breaks ECDH P-256 |
| Wi-Fi passphrase | In the board's flash image | Access to the network | Until the image is replaced | Not applicable; it authenticates |
| Mutual-TLS example | Network | Carrier traffic between two nodes | One connection | Depends on OpenSSL's default key exchange, which the example does not set |
| Release checksums | Public | Integrity of a download against the checksum file of the same release; no signature, so not who made it | Each release, indefinitely | Not applicable; no signature |
