---
title: "My Problem With Confidential Computing"
date: 2026-12-26T16:50:26+01:00
showtoc: false
draft: false
build:
  list: never
  render: always
sitemap:
  disable: true
searchHidden: true
robotsNoIndex: true
---
Confidential Computing is the marketing name given to a set of technologies that allow a remote user to use a system without trusting the system administrator[^cc-def]. Think in the context of a Cloud: the ability to launch a VM that is completely isolated from the host provider, so that the host provider cannot inspect or modify it in a way that would be transparent to the remote user.

This covers a wide range of technical features offered by silicon vendors under names such as SEV-SNP for AMD[^amd-sev] and TDX for Intel[^intel-tdx]. However, they share three core features in common:
 * they are an extension of their virtualization features: i.e. the remote user owns a VM on the host provider's hardware that is isolated from the host provider.
 * they use per-VM memory encryption.
 * they allow the user to request signed documents to prove that the VM they are running is indeed using Confidential Computing.

This last point is the cornerstone of this technology: without the ability to prove that CC is enabled by introspecting the VM, one can only rely on the claim made by the remote host provider or Cloud, breaking one of the key benefits of CC, which is to consider this provider as untrusted.

The way a process running in such a Confidential VM can request an attestation is a detail[^request-attestation]. We don't even need to assume here that the link between this VM Trusted Execution Environment (TEE) and the attestation engine located on the CPU package is trusted. The only thing that matters is the signature covering the measurements and the freshness token (nonce):
 * thanks to a nonce provided by the user (or more likely, a remote verifier owned by the user), one can be sure that the same attestation is not being replayed.
 * thanks to the launch measurements contained in the attestation report, one can verify they are talking to the right service/system[^launch-measurement].
 * thanks to the signature attached to this attestation, one can be sure that the attestation is genuine.

The certificate chain used to validate the signature can be obtained through any means and generally looks like this[^cert-chain]:

`Silicon Vendor root CA -> Intermediate cert -> CPU signing cert (unique to a CPU package)`

A very important thing to realize is that the CPU signing key can change[^key-rotation].

Indeed, if a given firmware (the piece of code that runs the signing service inside the CPU hardware security module) is affected by a vulnerability, you do not want the next firmware (the one with a fix) to share the same signing key that might have been compromised. So, in practice, the CPU signing key is generated like this[^key-derivation]: `KDF(seed, TCB_VERSION)`.

Where `TCB_VERSION` (Trusted Computing Base version) is the firmware version.

### This is where the problem starts.

For a while, I assumed that this seed was fused into the silicon at manufacturing time and that no one (including the silicon vendor) would know it. I also assumed that this was what people meant when they were saying that silicon vendors were outside of the threat model for CC. Indeed, it seemed impossible to prove that they've never actually read this seed.

But then I realized: how can the silicon vendor sign a new CPU signing certificate if they don't know the seed, and thus don't know what new public key is expected for a given CPU package and an arbitrary TCB version? A certificate is no more than a signed public key with some metadata.
If a new key pair is generated for each firmware version based on the secret seed, how can Intel or AMD know which public key legitimately belongs to a genuine CPU at a given TCB version when issuing a certificate?

The solution is very simple: they know the seeds (or can re-derive them)[^vendor-seeds].

Thus, every time they issue a firmware update for their CPUs, they know which signing key to expect and can derive the corresponding public key themselves to sign and issue a valid certificate for a given CPU and TCB version[^cert-issuance]. This is also why you need to talk to the silicon vendor's certificate service (or a local cache of it) in order to validate an attestation: before you can verify a signature for a CPU at a given TCB version, you need the vendor to have issued the matching signing certificate for that CPU.

### Now what does that mean?

Here is what we know: somewhere at Intel and AMD, there is a system that can produce the seeds (or derived keys) for all of their CPUs[^vendor-key-infra]. Even if those secrets are managed inside HSMs on the vendor's backend, each CPU's seed still had to leave that boundary at some point during manufacturing to be fused onto its target package.

And here is what that means: anyone who gains access to that system can compromise the attestation guarantees of the entire ecosystem worldwide[^teefail].

What makes this even more worrying is that the compromise of a single seed is already very bad, as an attacker can derive the private key for any TCB version of that CPU and forge valid attestations/quotes—paired with legitimate vendor-signed certificates—without any verifier knowing. This is partially why Intel started working on a program to disclose who owns which hardware[^intel-poe].

### Is this problem inherent to CC?

This is where things become very interesting to me: here we only talked about Intel and AMD, but Arm also designed a Confidential Computing architecture for their CPUs called Arm CCA[^arm-cca]. It uses a completely different attestation mechanism based on DICE[^dice], which doesn't require the silicon vendor to be able to re-derive the CPU's attestation keys on demand.

I will look into Arm CCA in more detail in a future blog post.

[^cc-def]: The [Confidential Computing Consortium](https://confidentialcomputing.io/) defines Confidential Computing in *A Technical Analysis of Confidential Computing* as "the protection of data in use by performing computation in a hardware-based, attested Trusted Execution Environment."
[^amd-sev]: See the [AMD SEV-SNP ABI Specification (Publication #56860)](https://www.amd.com/content/dam/amd/en/documents/developer/56860.pdf).
[^intel-tdx]: See the [Intel Trust Domain Extensions (Intel TDX) Technical Overview](https://www.intel.com/content/www/us/en/developer/articles/technical/intel-trust-domain-extensions.html).
[^request-attestation]: On AMD SEV-SNP, a guest requests an attestation report from the AMD Secure Processor using the `MSG_REPORT_REQ` message over `SNP_GUEST_REQUEST` — see [AMD Publication #56860](https://www.amd.com/content/dam/amd/en/documents/developer/56860.pdf). On Intel TDX, a guest obtains a local report via `TDG.MR.REPORT` and requests a signed quote via the `GetQuote` hypercall — see the [Intel TDX Guest-Host Communication Interface (GHCI) Specification](https://www.intel.com/content/www/us/en/content-details/726790/guest-host-communication-interface-ghci-for-intel-trust-domain-extensions-intel-tdx.html).
[^launch-measurement]: On AMD SEV-SNP, the launch digest (`MEASUREMENT`) is computed across initial guest pages during `SNP_LAUNCH_START` / `SNP_LAUNCH_UPDATE` / `SNP_LAUNCH_FINISH` ([AMD Publication #56860](https://www.amd.com/content/dam/amd/en/documents/developer/56860.pdf)). On Intel TDX, initial TD build measurements are captured in `MRTD` (alongside runtime measurement registers `RTMR`) — see the [Intel TDX Module Base Architecture Specification](https://www.intel.com/content/www/us/en/developer/articles/technical/intel-trust-domain-extensions-intel-tdx-module-base-architecture-specification.html).
[^cert-chain]: On AMD SEV-SNP, the Versioned Chip Endorsement Key (VCEK) signs the attestation report directly, chaining to the AMD SEV Key (ASK) and AMD Root Key (ARK) — see the [AMD VCEK Certificate and KDS Interface Specification (Publication #57230)](https://www.amd.com/en/developer/sev.html). On Intel TDX/SGX, there is one additional indirection: the Provisioning Certification Key (PCK) certifies the Quoting Enclave's (`TDQE`/`QE`) Attestation Key, which signs the quote — see the [Intel SGX DCAP ECDSA Orientation Guide](https://download.01.org/intel-sgx/latest/dcap-latest/linux/docs/DCAP_ECDSA_Orientation.pdf).
[^key-rotation]: Both vendors bind attestation keys to the platform's TCB so that security updates rotate the signing key and prevent rollback to compromised firmware. See [AMD Publication #57230](https://www.amd.com/en/developer/sev.html) for AMD's VCEK versioning, and the [Intel SGX TCB Recovery Whitepaper](https://www.intel.com/content/www/us/en/developer/articles/technical/intel-sgx-tcb-recovery-whitepaper.html) for Intel's TCB recovery and key rotation model.
[^key-derivation]: On AMD SEV-SNP, the VCEK is derived from the chip-unique root secret and the platform's TCB version (bootloader, TEE OS, SNP firmware, and microcode SVNs) — see [AMD Publication #57230](https://www.amd.com/en/developer/sev.html). On Intel SGX/TDX, the PCK is derived from the CPU's fused provisioning root key and the platform's TCB (`CPUSVN` and `PCEISVN`) — see the [Intel SGX PCK Certificate and CRL Profile Specification](https://api.portal.trustedservices.intel.com/documents/Intel_SGX_PCK_Certificate_CRL_Spec-1.5.pdf).
[^vendor-seeds]: Both AMD's Key Distribution Service (KDS) and Intel's Provisioning Certification Service (PCS) rely on backend infrastructure that can derive the expected public key for any genuine processor and TCB level. On Intel multi-package platforms, for example, Intel explicitly documents that the platform provisioning root keys are sent (encrypted in a Platform Manifest) to Intel's Registration Service so Intel can derive the public PCK keys and issue PCK certificates — see [Introduction to Remote Attestation for Multi-Package Platforms](https://www.intel.com/content/www/us/en/developer/articles/technical/introduction-remote-attestation-multi-package.html). For AMD, see [AMD Publication #57230](https://www.amd.com/en/developer/sev.html).
[^cert-issuance]: On AMD SEV-SNP, a verifier or host queries the AMD KDS API with the chip's `HWID` and `TCB_VERSION` parameters to retrieve the signed VCEK certificate ([AMD Publication #57230](https://www.amd.com/en/developer/sev.html)). On Intel SGX/TDX, the platform (or a local PCCS cache) queries Intel's PCS with the platform's encrypted `PPID`, `PCEID`, and `CPUSVN` (after platform registration on multi-package systems) to retrieve the signed PCK certificate ([Intel PCS API Documentation](https://api.portal.trustedservices.intel.com/content/documentation.html)).
[^vendor-key-infra]: Public documentation on the exact backend infrastructure is limited, but Intel's factory provisioning of the Root Provisioning Key (and its retention by Intel, unlike the Root Seal Key) is analyzed in Costan & Devadas, [Intel SGX Explained (IACR ePrint 2016/086)](https://eprint.iacr.org/2016/086.pdf), and Intel's backend derivation of PCK public keys from platform provisioning root keys is explicitly described in [Introduction to Remote Attestation for Multi-Package Platforms](https://www.intel.com/content/www/us/en/developer/articles/technical/introduction-remote-attestation-multi-package.html). For AMD's KDS issuing VCEK certificates from manufacturing-provisioned chip secrets, see [AMD Publication #57230](https://www.amd.com/en/developer/sev.html).
[^teefail]: For a concrete example of what happens when attestation keys are extracted, see [TEE.fail](https://tee.fail/). Using a low-cost physical DDR5 memory bus interposer on fully patched Intel TDX/SGX and AMD SEV-SNP systems, researchers extracted secret attestation keys—allowing them to forge valid attestation quotes and even compromise downstream systems (such as NVIDIA Confidential Computing) that rely on CPU attestation.
[^intel-poe]: Intel's [Platform Ownership Endorsement (POE)](https://github.com/intel/confidential-computing.tee.dcap.poe) allows a platform owner (such as a cloud provider) to cryptographically endorse which specific physical hardware they own and operate using signed CoRIM manifests. This lets verifiers reject quotes from hardware outside a trusted custodian's fleet, limiting the blast radius of a single compromised CPU.
[^arm-cca]: See the [Arm CCA Extensions](https://support.arm.com/documentation/den0125/400/Arm-CCA-Extensions).
[^dice]: See the [TCG DICE Attestation Architecture](https://trustedcomputinggroup.org/resource/dice-attestation-architecture/).
