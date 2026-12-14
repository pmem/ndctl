---
layout: page
---

# NAME

ndctl-load-keys - load the kek and encrypted passphrases into the
keyring

# SYNOPSIS

>     ndctl load-keys [<options>]

# DESCRIPTION

The *load-keys* command loads the master key (*kek*) and the encrypted
passphrases for all NVDIMMs into the user keyring maintained by the
kernel. The command is expected to be called during initialization and
before the libnvdimm kernel module is loaded, typically from an initrd.
This is typically set up using a modprobe config that calls the command
before module load.

<div class="note">

All key files are expected to be in the format:
nvdimm\_\<id>\_hostname  
The `'_`' character is used to delimit the different components in the
file name. Within the hostname, the `'_`' character is allowed since it
is the last component of the file name.

</div>

<div class="note">

This command is typically never called directly by a user.

</div>

# OPTIONS

`-p; --key-path=`  
Path to where key related files reside. This parameter is optional and
the default location is {ndctl_keysdir}.

`-t; --tpm-handle=`  
Provide a TPM handle (should be a string such as 0x81000001). If the key
path ({ndctl_keysdir}) contains a file called tpm.handle which contains
the handle string, then this option may be left out, and the tpm handle
will be obtained from the file. If both are present, then this option
will override (but not overwrite) anything that is in the file.

# CXL SERIAL NUMBER KEY MISMATCH

This section applies to passphrase-protected CXL NVDIMMs that fail to
auto-unlock after reboot on kernels without commit 8a80d3d65cd0, or that
fail to auto-unlock after upgrading to a kernel with that fix. It does
not apply to NVDIMMs without a passphrase or devices that unlock
normally.

Kernels without the fix look up passphrase keys using hexadecimal serial
numbers, while ndctl names them using decimal. The mismatch affects
serial numbers of 10 or greater. The fix, included in Linux 7.3 and some
stable kernels, uses unsigned decimal for both. Devices with serial
number bit 63 set may need their saved keys migrated after upgrading.

The examples below use nmem0 for the affected nvdimm and the default key
path:

    # keydir={ndctl_keysdir}

## Recovery on a kernel without the fix

Confirm that the device is locked:

    # ndctl list -i -d nmem0 | jq -r '.[].dimms[0].security'
    locked

If it reports *disabled*, the device has no passphrase enrolled and this
is a different problem. If it reports *unlocked*, there is nothing to
recover.

Check whether the device is affected by the serial number mismatch. Show
the decimal *id* that ndctl uses to name the key, and the hexadecimal
serial number of the CXL memdev that backs nmem0:

    # id=$(cat /sys/bus/nd/devices/nmem0/cxl/id)
    # prov=$(cat /sys/bus/nd/devices/nmem0/cxl/provider)
    # serial=$(cat /sys/bus/cxl/devices/${prov}/../serial)
    # echo "$id $serial"

If the *id* is 10 or greater, or is negative, the device is affected.
Confirm that the key blob ndctl saved exists:

    # ls "${keydir}/nvdimm_${id}_$(hostname).blob"

If the blob is missing, this recovery procedure does not apply. Check
that the correct key directory and hostname are being used.

Copy the blob to a name that uses the hexadecimal serial number, without
its 0x prefix, so that *load-keys* also installs the key the kernel
requests:

    # hexid=${serial#0x}
    # cp "${keydir}/nvdimm_${id}_$(hostname).blob" \
         "${keydir}/nvdimm_${hexid}_$(hostname).blob"

Reload the keys and enable the dimm. *load-keys* names each key after
its blob file, so the copy is installed as the key the kernel requests:

    # ndctl load-keys
    # ndctl enable-dimm nmem0
    # ndctl list -i -d nmem0 | jq -r '.[].dimms[0].security'
    unlocked

## Migration after upgrading to a fixed kernel

Only serial numbers with bit 63 set need to be migrated. Their blob is
named by the negative *id* that the previous kernel reported, while the
fixed kernel requests the key by the unsigned decimal serial number.
Other serial numbers require no migration. A hexadecimal copy made by
the recovery procedure above is no longer used and may be removed.

Copy the blob from the previous negative *id* to the current *id*. Shell
arithmetic cannot portably represent these values, so compute the
previous *id* with bc(1), which must be installed:

    # id=$(cat /sys/bus/nd/devices/nmem0/cxl/id)
    # oldid=$(echo "$id - 2^64" | bc)
    # cp "${keydir}/nvdimm_${oldid}_$(hostname).blob" \
         "${keydir}/nvdimm_${id}_$(hostname).blob"

Reload the keys and enable the dimm:

    # ndctl load-keys
    # ndctl enable-dimm nmem0
    # ndctl list -i -d nmem0 | jq -r '.[].dimms[0].security'
    unlocked

# THEORY OF OPERATION

The Intel Device Specific Methods (DSM) specification v1.7 and v1.8
\[1\] introduced the following security management operations: enable
passphrase, update passphrase, unlock DIMM, disable security, freeze
security, secure (crypto) erase, overwrite, master passphrase enable,
master passphrase update, and master passphrase secure erase.

The security management for NVDIMMs is comprised of two parts. The front
end uses the Linux key management framework (trusted and encrypted keys
\[2\]) to store the encrypted passphrases in the kernel-managed keyring.
The interface for this is the *keyutils* utility which uses the key
management APIs in the Linux kernel. The back end takes the decrypted
payload (which is the DIMM passphrase) and passes it to the DIMM.

Unlike other DSMs which are composed by libndctl and sent to the kernel
via an ioctl, the security DSMs are managed through the *security* sysfs
attribute under the *dimm* device. A *key-ID* is written to the
*security* attribute and the kernel pulls the associated key material
from the user keyring that is maintained by the kernel.

The security process begins with the generation of a *master key* that
is used to seal (encrypt) the passphrase for the DIMM. There can either
be one common *master key* that is used to encrypt every DIMM’s
passphrase, or a separate key can be generated for each DIMM. The
*master key* is also referred to as the *key-encryption-key* (kek). The
*kek* can either be generated by the TPM (Trusted Platform Module) on
the system, or alternatively, the *System Master Key* can also be used
as the *kek*

For testing purposes a user key with randomized payload can also be used
as a *kek*. See \[2\] for details. To perform any security operations,
it is expected that the *kek* has been added to the kernel’s user
keyring as shown in example below:

    # keyctl show
    Session Keyring
     736023423 --alswrv      0     0  keyring: _ses
     675104189 --alswrv      0 65534   \_ keyring: _uid.0
     680187394 --alswrv      0     0       \_ trusted: nvdimm-master

Before performing any of the security operations, all the regions
associated with the DIMM in question need to be disabled. For the
*overwrite* operation, in addition to the *regions*, the *dimm* also
needs to be disabled.

\[1\] <http://pmem.io/documents/NVDIMM_DSM_Interface-V1.8.pdf>  
\[2\]
<https://www.kernel.org/doc/Documentation/security/keys/trusted-encrypted.rst>

The following sub-sections describe specifics of each security feature.

## UNLOCK

Unlock is performed by the kernel, however a preparation step must
happen before the unlock DSM can be issued by the kernel. It is expected
that from the initramfs, a setup command (ndctl *load-keys*) is executed
before the libnvdimm module is loaded by modprobe. This command will
inject the *kek* and the encrypted passphrases into the kernel’s user
keyring. During the *probe* of the libnvdimm driver, it will:

1.  Check the security state of the device and see if the DIMM is locked

2.  Request the associated encrypted passphrase from the kernel’s user
    key ring

3.  Use the *kek* to decrypt the passphrase

4.  Create the unlock DSM, copy the decrypted payload into the DSM

5.  Issue the DSM to unlock the DIMM

If the DIMM is already unlocked, the kernel will attempt to revalidate
the passphrase. If we fail to revalidate the passphrase, the kernel will
freeze the security and disallow any further security configuration
changes. A kernel module parameter is available to override this
behavior.

## SETUP USER PASSPHRASE

To setup the passphrase for a DIMM, it is expected that the *kek* to be
used is present in the kernel’s user keyring. The *kek* encrypts the
DIMM passphrase using the *enc32* key format. The plaintext passphrase
is never provided by or made visible to the user. It is instead randomly
generated by the kernel and userspace does not have access to it. Upon
encryption, a binary blob of the passphrase is written to the passphrase
blob storage directory ({ndctl_keysdir}). The user is responsible for
backing up the passphrase blobs to a secure location.

## UPDATE USER PASSPHRASE

The update user passphrase operation uses the same DSM command as enable
user passphrase. Most of the work is done on the key management side.
The user has the option of providing a new *kek* for the new passphrase,
but continuing to use the existing *kek* is also acceptable. The
following operations are performed for *update-passphrase*:

1.  Remove the encrypted passphrase from the kernel’s user keyring.

2.  Rename the passphrase blob to old.

3.  Load this old passphrase blob into the keyring with an "old" name.

4.  Create the new passphrase and encrypt with the *kek*.

5.  Send DSM with the old and new decrypted passphrases.

6.  Remove old passphrase and the passphrase blob from the keyring.

## REMOVE USER PASSPHRASE

The *key-ID* for the passphrase to be removed is written to sysfs. The
kernel then sends the DSM to disable security, and the passphrase is
then removed from the keyring, and the associated passphrase blob is
deleted.

## CRYPTO (SECURE) ERASE

This operation is similar to remove-passphrase. The kernel issues a
WBINVD instruction before and after the operation to ensure no data
corruption from a stale CPU cache. Use ndctl’s sanitize-dimm command
with the `--crypto-erase` option to perform this operation.

## OVERWRITE

This is invoked using `--overwrite` option for ndctl *sanitize-dimm*.
The overwrite operation wipes the entire NVDIMM. The operation can take
a significant amount of time. NOTE: When the command returns
successfully, it just means overwrite has been successfully started, and
not that the overwrite is complete. Subsequently, *ndctl wait-overwrite*
can be used to wait for the NVDIMMs that are performing overwrite. Upon
successful completion of an overwrite, the WBINVD instruction is issued
by the kernel. If both --crypto-erase and --overwrite options are
supplied, then crypto-erase is performed before overwrite.

## SECURITY FREEZE

This operation does not require a passphrase. This will cause any
security command other than a status query to be locked out until the
next boot.

## MASTER PASSPHRASE SETUP, UPDATE, and CRYPTO ERASE

These operations are similar to the user passphrase enable and update.
The only difference is that a different passphrase is used. The master
passphrase has no relation to the master key (*kek*) which is used for
encryption of either passphrase.

# COPYRIGHT

Copyright © 2016 - 2022, Intel Corporation. License GPLv2: GNU GPL
version 2 <http://gnu.org/licenses/gpl.html>. This is free software: you
are free to change and redistribute it. There is NO WARRANTY, to the
extent permitted by law.
