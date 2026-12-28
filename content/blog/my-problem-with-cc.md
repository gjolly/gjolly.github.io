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
Confidential Computing (CC) is the marketing name given to a set of technologies that allow a remote user to use a system without having to trust its administrator.[^1]

Think in the context of a Cloud. You want to launch a VM on somebody else's hardware without giving that person the ability to inspect its memory or silently modify its execution.

This covers a wide range of technical features offered by silicon vendors under names such as SEV-SNP for AMD[^2] and TDX for Intel.[^3]

For the purpose of this article, I will focus on these two technologies. They share three interesting properties:

- They extend existing hardware virtualization features to isolate a VM from its host.
- They use per-VM memory encryption.
- They allow a remote user to obtain cryptographic evidence that their VM is indeed running inside a Confidential Computing environment.

This last point is the cornerstone of the technology.

Without the ability to independently verify that CC is enabled, one can only rely on the claim made by the remote host provider or Cloud, defeating one of the main purposes of CC, which is precisely to consider that provider as untrusted.

## A quick reminder about remote attestation

The exact mechanism through which a process running inside a Confidential VM requests an attestation from the underlying hardware is an implementation detail that I will happily leave to the reader.[^4]

What interests us here is that the hardware can produce a signed document containing, among other things:

- Measurements of the initial state of the VM.
- Information about the security version of the underlying platform.
- Some arbitrary data provided by the VM.

This last field is particularly useful. It allows us to include a freshness token (*nonce*) provided by a remote verifier, as well as, for example, the hash of a public key generated inside the VM.

With the appropriate verification protocol, we can establish that:

- The attestation is fresh.
- The VM was initialized with the expected software and configuration.[^5]
- The cryptographic identity of the service we are communicating with belongs to that VM.
- The underlying hardware meets our security requirements.

And, of course, all of this relies on our ability to verify the signature covering that document.

For the sake of simplicity, I will call the hardware-associated key that directly or indirectly authenticates this document the **endorsement key**.[^6]

The corresponding certificate is issued by the silicon vendor.

The resulting chain of trust looks roughly like this:

```mermaid
flowchart TD
    A["Silicon vendor's root CA"] --> B["Intermediate CA"]
    B --> C["Hardware endorsement certificate"]
    C --> D["Signed attestation"]
    D --> E["Remote verifier"]
```

There are a few additional levels of indirection depending on the implementation, but they don't fundamentally change what I want to discuss here.

Once I trust the silicon vendor's root certificate, I can verify an attestation without having to trust the Cloud provider that delivered it to me.

So far, so good.

## Trusting the silicon vendor

One thing that is generally well understood about Confidential Computing is that the silicon vendor is outside of the threat model.

You have to trust Intel or AMD.

For a long time, I thought this was a relatively uninteresting limitation.

Of course I have to trust Intel when I buy an Intel CPU. I have to trust that they implemented the instructions correctly, that their memory encryption engine does what they claim it does, that their random number generator is reasonably good and that they haven't deliberately introduced a backdoor somewhere in the processor.

There is only so much I can do to independently verify any of this.

I also assumed that somewhere inside the CPU was a randomly generated secret, unique to that particular piece of silicon, from which the processor could derive its endorsement key.

I assumed that this secret was generated during manufacturing and that nobody, including the silicon vendor, would ever need to know it.

At most, I thought, I had to trust the manufacturer when they told me they hadn't kept a copy.

After all, this is more or less what I would expect from a hardware security module.

It turns out that my understanding of the problem was incomplete.

## A very important property of the endorsement key

There is a rather interesting requirement for an endorsement key.

**It needs to be replaceable.**

Imagine a vulnerability is discovered in the firmware responsible for producing attestations. Imagine that this vulnerability allows an attacker to extract the private endorsement key from a processor.

The silicon vendor fixes the vulnerability and releases a firmware update.

What happens to the extracted key?

Well, nothing. The attacker still has it.

They can continue producing perfectly valid signatures and, unless something else changes, a remote verifier has no way of distinguishing those signatures from legitimate ones.

Worse, the attacker could simply claim to be running the new, patched firmware.

One of the mechanisms used to address this problem is to associate endorsement keys with a particular security version of the underlying hardware and software. This is generally referred to as the Trusted Computing Base (TCB) version.[^7]

Conceptually, the endorsement key is derived as follows:[^8]

```text
endorsement_key = KDF(secret_seed, TCB_VERSION)
```

Where `KDF` is a Key Derivation Function and `TCB_VERSION` represents the security versions of the relevant components of the platform.

When the security version changes, the processor can derive a new endorsement key.

```mermaid
flowchart TD
    A["Hardware secret"] --> B["Key derivation"]
    C["TCB version 1"] --> B
    B --> D["Endorsement key 1"]

    A --> E["Key derivation"]
    F["TCB version 2"] --> E
    E --> G["Endorsement key 2"]

    D --> H["Previous security version"]
    G --> I["Updated security version"]
```

A remote verifier can then decide to stop accepting attestations associated with the vulnerable security version.

An attacker who extracted the previous endorsement key should be unable to derive the new one.

This is a very useful property. It allows us to recover from certain classes of vulnerabilities without having to replace the physical processor.

## This is where the problem starts

A few months ago, something occurred to me.

If the processor generates a new endorsement key when its security version changes, **how does the silicon vendor know which public key to certify?**

Remember that the whole point of the endorsement certificate is to establish that a given public key belongs to genuine hardware running at a particular security level.

The silicon vendor cannot simply accept an arbitrary public key sent by a customer and issue a certificate for it. That would make the whole attestation mechanism rather pointless.

Now imagine a processor that was manufactured five years ago.

A vulnerability is discovered today. The manufacturer releases an update introducing a new security version. The processor derives a new endorsement key.

Somehow, the manufacturer needs to be able to issue a certificate for that key.

How?

There are several ways one could design such a protocol.

One particularly convenient solution is for the manufacturer to have access to the secret material necessary to derive the expected endorsement key themselves.

And this is where things started getting rather uncomfortable for me.

Both Intel and AMD have deployed Confidential Computing architectures in which the silicon manufacturer's infrastructure has access to secret material used in the derivation of endorsement keys.[^9]

In some cases, these secrets originate during manufacturing. In others, they are generated when a server is assembled and subsequently communicated to the manufacturer through an encrypted registration protocol.

There are also differences in whether these secrets are permanently retained by the manufacturer or supplied again whenever a certificate needs to be issued.

The details are vendor-specific, CPU-generation-specific and, quite frankly, sufficiently complicated that they deserve an article of their own.

But the general idea can be illustrated as follows:

```mermaid
flowchart TD
    subgraph Hardware["Physical server"]
        A["Secret material"] --> B["Key derivation"]
        B --> C["Private endorsement key"]
        C --> D["Attestation"]
    end

    subgraph Vendor["Silicon vendor's infrastructure"]
        E["Corresponding secret material"] --> F["Key derivation"]
        F --> G["Expected public key"]
        G --> H["Endorsement certificate"]
    end

    T["Security version"] --> B
    T --> F

    D --> I["Remote verifier"]
    H --> I
```

This also explains why silicon vendors operate certificate provisioning services from which a platform operator or verifier can retrieve the certificates associated with a particular hardware identity and security version.[^10]

What I had assumed to be a secret confined to a physical piece of hardware can, depending on the implementation, also be available to infrastructure operated by its manufacturer.

## Now what does that mean?

There is a fairly significant difference between the following two statements.

> I trust Intel to manufacture a processor that implements the security properties described in its documentation.

And:

> I trust Intel to securely operate an infrastructure containing highly sensitive cryptographic material for millions of processors, potentially throughout their entire operational lifetime.

I was perfectly comfortable with the first statement.

I am considerably less comfortable with the second.

Somewhere in the silicon vendor's infrastructure, there are systems responsible for managing cryptographic material involved in the provisioning of hardware identities.[^11]

AMD explicitly documents the use of Hardware Security Modules (HSMs) within its Key Distribution System. What remains unclear is the extent to which such architectures enforce key non-exportability, separation of duties, compartmentalization and independent auditing.

But I would quite like to know.

- What exactly is retained by the silicon vendor?
- Can the infrastructure reproduce the private endorsement key of an existing processor?
- Is it cryptographically restricted to producing public keys and certificates?
- How are these secrets provisioned during manufacturing?
- How are backups handled?
- What would happen if part of this infrastructure were compromised?
- How would such a compromise be detected?
- How would I, as a remote verifier, become aware of it?

Public documentation provides surprisingly few answers to these questions.

There is also the question of what happens when the adversary is sufficiently powerful to compromise or compel the cooperation of the silicon vendor itself.

This is particularly relevant when Confidential Computing is presented as a solution to problems involving digital sovereignty and access to sensitive data by foreign governments.

I don't need to assume that any government has obtained access to this infrastructure to consider this a legitimate question.

## How many keys do you actually need to compromise?

There is another rather unfortunate property of remote attestation.

As a remote user launching a Confidential VM on a public Cloud, I generally have no idea which physical processor will be executing my workload.

I don't particularly care either.

What I care about is that it is a genuine processor, manufactured by a vendor I trust, running a sufficiently recent security version and executing the software I expect.

This means that, in many deployments, an attacker does not need to compromise the endorsement keys of millions of processors.

**One might be enough.**

Imagine that I operate a service that releases an encryption key to a VM after successfully verifying its attestation.

An attacker in possession of a suitable endorsement private key could potentially produce an attestation containing exactly the measurements I expect, the nonce I just generated and the public key of a service they control.

My verifier could happily validate the certificate chain, check the measurements, verify the signature and release the encryption key.

Meanwhile, the attacker might be running my workload on a Raspberry Pi.

There is no need to break memory encryption, exploit the hypervisor or even run a Confidential VM in the first place.

The consequences of extracting attestation keys are far from theoretical. The researchers behind [TEE.fail](https://tee.fail/) demonstrated precisely this class of problem on Intel hardware.[^12]

Now consider what happens when the compromised secret is sufficiently fundamental to derive endorsement keys for subsequent security versions.

Updating the firmware of the legitimate processor might not achieve very much.

The attacker can potentially derive the new key as well.

At that point, recovery may require identifying the compromised hardware identity, revoking it and ensuring that every relevant verifier receives and enforces the updated revocation information.

And this assumes that somebody has detected the compromise in the first place.

Intel has been working on an interesting mechanism called Platform Ownership Endorsement (POE), which allows remote verifiers to restrict the hardware identities they accept to those belonging to trusted platform operators.[^13]

This is an improvement. It considerably reduces the usefulness of compromising an arbitrary processor purchased on eBay.

It does, however, leave open the question of what happens when the identity of a processor belonging to an authorized operator can itself be reproduced.

## Is this problem inherent to Confidential Computing?

I don't think so.

There is no fundamental reason why a manufacturer should have to retain the ability to reproduce a processor's private endorsement keys throughout its lifetime.

One could imagine a processor generating its own secret internally, having its initial public identity certified during manufacturing and subsequently using that identity to establish a chain of trust for new versions of its firmware.

The manufacturer would still be trusted to manufacture the hardware correctly and to certify its initial identity.

But the security of an existing hardware identity would depend much less on the continued confidentiality of secrets held by the manufacturer.

This is where things become particularly interesting to me.

So far, I have only discussed Intel and AMD. Arm has also designed a Confidential Computing architecture called Arm CCA.[^14] Its approach to layered attestation, together with technologies such as the Device Identifier Composition Engine (DICE),[^15] offers an interesting opportunity to explore different ways of establishing and maintaining hardware identities.

I might look into Arm CCA in more detail in a future blog post.

In the meantime, there is one fairly simple question that I would like to see answered.

**Once a processor has left the factory, is its manufacturer still cryptographically capable of impersonating it?**

And if the answer is yes, what additional trust assumptions does this introduce, and how much visibility do we actually have into the security of the infrastructure on which these guarantees depend?

[^1]: The Confidential Computing Consortium defines Confidential Computing in [A Technical Analysis of Confidential Computing, v1.2 (November 2022), section 2](https://confidentialcomputing.io/wp-content/uploads/sites/10/2023/04/CCC-A-Technical-Analysis-of-Confidential-Computing-v1.2_updated_2022-11-02.pdf#page=5) as “the protection of data in use by performing computation in a hardware-based, attested Trusted Execution Environment.” This article focuses specifically on confidential virtual machines.

[^2]: [AMD SEV-SNP Firmware ABI Specification, Publication 56860, Revision 1.58 (May 2025)](https://www.amd.com/content/dam/amd/en/documents/developer/56860.pdf).

[^3]: [Intel Trust Domain Extensions — Technical Overview](https://www.intel.com/content/www/us/en/developer/tools/trust-domain-extensions/overview.html).

[^4]: On AMD SEV-SNP, a guest requests an attestation report using `MSG_REPORT_REQ` through `SNP_GUEST_REQUEST`. On Intel TDX, a guest obtains a local report using `TDG.MR.REPORT` and requests a signed quote through `TDG.VP.VMCALL<GetQuote>`. See [AMD Publication 56860, Revision 1.58 (May 2025)](https://www.amd.com/content/dam/amd/en/documents/developer/56860.pdf) and the [Intel TDX Guest-Host Communication Interface Specification](https://www.intel.com/content/www/us/en/content-details/726790/guest-host-communication-interface-ghci-for-intel-trust-domain-extensions-intel-tdx.html).

[^5]: AMD SEV-SNP exposes the launch digest through `MEASUREMENT`. Intel TDX exposes initial measurements through `MRTD` and additional measurements through `RTMR`. See the [Intel TDX Module v1.5 Base Architecture Specification, Document 348549-003 (November 2023), section 12.1](https://cdrdv2-public.intel.com/795471/intel-tdx-module-1.5-base-spec-348549003.pdf#page=112). Binding attestation evidence to a communication endpoint is a separate protocol requirement. See also the IETF Internet-Draft [Using Attestation in TLS and DTLS](https://datatracker.ietf.org/doc/draft-fossati-seat-early-attestation/) (`draft-fossati-seat-early-attestation`).

[^6]: I use *endorsement key* as a generic term throughout this article. On AMD SEV-SNP, the VCEK or VLEK directly signs the attestation report. On Intel TDX, the PCK authenticates a Quoting Enclave report binding a separate attestation key, which signs the quote. See [AMD Publication 57230, Revision 1.05 (September 2026)](https://docs.amd.com/v/u/en-US/57230) and the [Intel TDX DCAP Quote Library API, Appendix A (pages 46–47)](https://download.01.org/intel-sgx/latest/dcap-latest/linux/docs/Intel_TDX_DCAP_Quoting_Library_API.pdf#page=46).

[^7]: This mechanism is generally referred to as TCB recovery. See [Intel SGX Trusted Computing Base Recovery (December 2019)](https://cdrdv2-public.intel.com/671176/intel-sgx-trusted-computing-base-recovery.pdf). A firmware update does not necessarily trigger an immediate endorsement key change. AMD explicitly supports separating firmware installation from the transition to a new endorsement key through `ReportedTcb`, described in [AMD Publication 56860, Revision 1.58 (May 2025), Section 3.4, p. 25](https://www.amd.com/content/dam/amd/en/documents/developer/56860.pdf#page=25).

[^8]: This formula is a conceptual simplification. AMD derives its VCEK from chip-specific secret material and component security versions. Intel's provisioning certification keys depend on processor or platform-specific provisioning material and security versions. See [AMD Publication 56860, Revision 1.58 (May 2025)](https://www.amd.com/content/dam/amd/en/documents/developer/56860.pdf) and [Intel DCAP Multi-Package Platform Architecture](https://cc-enabling.trustedservices.intel.com/intel-dcap-mp-ra/01/introduction/).

[^9]: Intel explicitly documented retaining the Root Provisioning Key in its original SGX architecture in [EPID Provisioning and Attestation Services (March 2016), p. 3](https://community.intel.com/legacyfs/online/drupal_files/managed/57/0e/ww10-2016-sgx-provisioning-and-attestation-final.pdf#page=3). Contemporary Intel multi-package platforms communicate encrypted provisioning secrets to Intel's registration infrastructure, which derives PCK public keys. Persistent retention depends on the registration mode. See [Intel PCS API Documentation](https://api.portal.trustedservices.intel.com/content/documentation.html). AMD explicitly maintains derivation seeds for its VLEK attestation mechanism, as documented in [AMD Publication 56860, Revision 1.58 (May 2025), Section 3.7, “Versioned Loaded Endorsement Key,” pp. 26–27](https://www.amd.com/content/dam/amd/en/documents/developer/56860.pdf#page=26). For its VCEK mechanism, AMD documents dynamic certificate generation from a hardware identifier and requested security versions in [AMD Publication 57230, Revision 1.05 (September 2026), chapters 3 and 4](https://docs.amd.com/v/u/en-US/57230). This suggests access to corresponding derivation material, although the exact backend implementation remains publicly unspecified. Independently, [NCC Group, *Security and Privacy Assessment: WhatsApp Message Summarization Service* (August 2025), p. 56](https://www.nccgroup.com/media/ymskbe40/ncc_group_metaplatforms_whatsapp-message_summarization_report_2025-08-27_v10.pdf#page=56), describes AMD's VCEK re-derivation process. I have found no explicit confirmation of the retention of individual CPU hardware fuse secrets on contemporary Intel Xeon processors either.

[^10]: See [AMD's Key Distribution System interface specification (Publication 57230, Revision 1.05, September 2026)](https://docs.amd.com/v/u/en-US/57230) and [Intel's Provisioning Certification Service API](https://api.portal.trustedservices.intel.com/content/documentation.html). Certificate chains and other verification collateral can be distributed through caches or supplied alongside the attestation evidence. The verifier does not necessarily need an online connection to the manufacturer.

[^11]: For a historical analysis of Intel's manufacturing and provisioning infrastructure, see Costan and Devadas, [Intel SGX Explained (2016), p. 86](https://www.css.csail.mit.edu/6.858/2017/readings/costan-sgx.pdf#page=86). For contemporary Intel platform registration, see the [Intel TDX Enabling Guide](https://cc-enabling.trustedservices.intel.com/intel-tdx-enabling-guide/02/infrastructure_setup/). AMD describes its KDS as an infrastructure comprising hardware security modules and supporting hardware and software in [AMD Publication 57230, Revision 1.05 (September 2026), p. 7](https://docs.amd.com/v/u/en-US/57230).

[^12]: [TEE.fail](https://tee.fail/) demonstrated the extraction of Intel attestation keys through physical DDR5 memory bus interposition and the production of fraudulent attestations. The researchers also demonstrated extraction of OpenSSL private keys from AMD SEV-SNP confidential VMs and attacks on NVIDIA Confidential Computing deployments relying on CPU attestation. Intel subsequently published [an operational recommendation to refresh PCK certificate revocation lists](https://community.intel.com/t/intel-operational-update-recommendation-to-refresh-intel-sgx-tdx-pck-crl/135699/1).

[^13]: [Intel Platform Ownership Endorsements for Confidential Computing](https://www.intel.com/content/www/us/en/developer/articles/technical/software-security-guidance/technical-documentation/platform-ownership-endorsements.html). Intel recommends signed CoRIM manifests to associate platform identities with trusted custodians. See also the [open-source implementation](https://github.com/intel/confidential-computing.tee.dcap.poe).

[^14]: [Arm Confidential Compute Architecture](https://support.arm.com/documentation/den0125/400/Arm-CCA-Extensions) and the IETF Internet-Draft [Arm's Confidential Compute Architecture Reference Attestation Token](https://datatracker.ietf.org/doc/draft-ffm-rats-cca-token/) (`draft-ffm-rats-cca-token`).

[^15]: [TCG DICE Attestation Architecture](https://trustedcomputinggroup.org/resource/dice-attestation-architecture/). DICE provides mechanisms for deriving layered cryptographic identities from device-specific secrets and software measurements. The security properties of any particular implementation depend on how its initial device secret is generated and protected.
