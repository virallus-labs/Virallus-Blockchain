# 🦠 Virallus — NFT Infrastructure on Base

**Virallus** is a next-generation NFT collection and on-chain infrastructure built on **Base Mainnet**, designed for scalable minting, phased pricing, discount events, and secure token-based interactions.

This repository contains the **core smart contracts**, **deployment scripts**, and **test suites** for the Virallus ecosystem.

---

## 🔗 Live Contracts (Base Mainnet)

- **Virallus NFT (ERC-721A)**  
  `0x0FcC841c44b5b300D3358fd75Ce2c9B53F191E59`

- **ClaimToken Contract**  
  _(verified on Base Mainnet)_

> All contracts are fully verified on **BaseScan**.

---

## 🧬 Key Features

### Virallus NFT Contract
- ERC-721A (gas-optimized batch minting)
- Max supply enforcement
- Phased minting with per-phase caps
- Global & phase-based pricing
- Time-based discount events
- Owner mint & leftover discount mint
- Manual reveal (unrevealed → revealed metadata)
- ERC-2981 royalties
- Pausable & reentrancy-protected
- Admin / owner role separation

### ClaimToken Contract
- Secure off-chain signature-based claiming
- ECDSA verification
- One-time claim protection
- Owner-controlled signer & token
- Safe ERC20 transfers

---

## 🧱 Tech Stack

- **Solidity** `^0.8.x`
- **Foundry** (forge / cast / anvil)
- **ERC-721A** — Chiru Labs
- **OpenZeppelin Contracts**
- **Base Network**

---

## 📂 Repository Structure

```text
.
├── src/                # Core smart contracts
│   ├── Virallus.sol
│   └── ClaimToken.sol
├── script/             # Deployment scripts (Foundry)
│   ├── DeployVirallus.s.sol
│   └── DeployClaimToken.s.sol
├── test/               # Test suites
├── lib/                # External libraries (submodules)
├── broadcast/          # Deployment artifacts
└── README.md
