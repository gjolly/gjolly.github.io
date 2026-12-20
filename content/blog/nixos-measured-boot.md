---
date: 2026-12-20T10:00:00Z
title: "Measured boot on my personal laptop"
tags: ["Linux", "NixOS", "UEFI", "Boot"]
---
*I wrote this post myself and used AI to verify my claims and check the grammar and syntax.*

---

Ever since I started working on a TPM-backed full disk encryption (FDE) solution for Ubuntu on Azure a few years ago, I've always wanted to apply the same setup on my local machine.

As described in [my other post](/blog/measured-boot/), measured boot allows you to record boot events one by one as they happen in append-only registers that live inside a TPM. These registers can then be used to seal and unseal secrets.

One very interesting trick is to seal your disk encryption key using these registers. That way, your disk can only be decrypted if your system booted the way you expected.

This "way you expected" can mean many things, and users or OS vendors might choose to check for various things in what is called a sealing policy.

## My personal threat model

Someone with physical access to my laptop and disk (SSD) shouldn't be able to:

- Access my data
- Modify my disk to trick me into booting a malicious OS that can unlock my disk

The first point is covered by FDE. The second is the problem I needed to solve.

### Why doesn't secure boot help here?

In theory, secure boot prevents the UEFI firmware from loading "untrusted" kernels. In practice, by default, secure boot only verifies that the EFI application it launches has been signed by a Microsoft-owned (or OEM) key.

Linux distros that support secure boot chainload the kernel so that only a small shim needs to be signed by Microsoft, but it doesn't change the overall picture.

#### There are two problems with this approach

First, what about old kernels — these days, a couple of weeks old could do — riddled with CVEs? UEFI and shim do offer ways to revoke compromised boot artifacts via dbx and SBAT levels, but (to the best of my knowledge) these are rarely used for kernels and mostly applied when a critical vulnerability affects the boot chain itself (e.g. BootHole — CVE-2020-10713).

Second, what about the initramfs and the command line? These are the two other boot components that need to be locked down and that are not automatically covered by secure boot. The initramfs is particularly problematic: this is where the program that asks you for your disk encryption key lives. Its unencrypted, unverified init script is also the first thing the kernel will launch. Without extra protection, anyone with access to your laptop could replace your initramfs with a compromised one. Your laptop would still boot nicely even with secure boot enabled, without you realizing that you just gave malware unlimited access.

### What I really want

Simply put, what I want is to make sure my laptop can only unlock my disk when booting the most recent kernel I installed while the system was running. A few more details matter: I only want it to boot using the initramfs and command line it was installed with, and I want to prevent any kind of extension from being loaded.

## Solution

Two things are needed to make this work. First, all the boot assets — kernel, initramfs, and command line — need to be wrapped into a single artifact (a Unified Kernel Image, or UKI) that is easy to measure and verify.

Then, on kernel install, we need to:

- Build the initramfs. The initramfs is dynamic and depends on your hardware config.
- Build the UKI containing the new kernel, initramfs, and command line.
- Modify the sealing policy to allow the laptop to unlock with the new kernel while still allowing it to boot with the current running kernel (in case rollback is needed).
- Remove the previous kernel from the policy to permanently revoke it.

This all sounds very complicated — and it kind of is. Fortunately, the systemd folks have been slowly enabling this over the years, and using a bit of NixOS magic and good old bash to glue everything together, I came up with a NixOS module that does exactly that: https://github.com/gjolly/nixos-measured-boot.

### The cherry on top

I was especially excited by the release of NixOS 26.11 because it comes with systemd v262, which adds one feature I was really looking for: protection against a compromised TPM.

Indeed, on top of the TPM PCR policy, I also use a passphrase asked at boot time. Before v262, that passphrase was only used to unlock the TPM along with the PCR policy. Now, it is also used to protect the encryption key itself — so even a compromised TPM wouldn't give an attacker access to my data on disk.

## Where secure boot could fit here

There is still one subtle gap with measured boot alone: it prevents a modified OS from unsealing your disk encryption key, not from booting in the first place. Without secure boot (with my own keys), someone with physical access could still replace my UKI/initrd with a malicious one, show a fake prompt at boot, and steal my PIN/passphrase.

That said, stealing the PIN alone isn't enough. The attacker would still need physical access to my laptop twice: once to replace my UKI/initrd, and then once again to access my TPM (with the original boot chain back in place) to be able to fully decrypt my disk. Assuming that PIN is only used here, this practical attack path doesn't worry me enough to go through the hassle of setting up my own PK/KEK/db keys — though I might consider it later.
