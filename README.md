# AA Wallet

ERC-4337 스마트 컨트랙트 월렛 — ERC-7579 모듈러 아키텍처, UUPS 업그레이드, Verifying Paymaster를 지원합니다.

## Overview

AA Wallet은 [ERC-4337 Account Abstraction](https://eips.ethereum.org/EIPS/eip-4337) 표준을 구현한 스마트 컨트랙트 월렛입니다. [OpenZeppelin v5.5](https://docs.openzeppelin.com/contracts/5.x/)의 `AccountERC7579` 프레임워크와 [eth-infinitism](https://github.com/eth-infinitism/account-abstraction)의 EntryPoint v0.8을 기반으로 하며, [ERC-7579](https://eips.ethereum.org/EIPS/eip-7579) 모듈러 아키텍처를 채택하여 확장성을 확보합니다.

### 주요 특징

- **ERC-4337 Account Abstraction** — EntryPoint v0.8 (`0x4337084D9E255Ff0702461CF8895CE9E3b5Ff108`) 호환
- **ERC-7579 모듈러 아키텍처** — Validator, Executor, Fallback, Hook 모듈 설치/제거
- **UUPS 업그레이드** — EIP-1967 프록시 기반 온체인 업그레이드
- **CREATE2 결정적 배포** — 팩토리를 통한 카운터팩추얼 주소 계산
- **Verifying Paymaster** — EIP-712 서명 기반 가스 스폰서링
- **소셜 복구 모듈** — M-of-N 가디언 기반 계정 복구
- **지출 한도 모듈** — 토큰별 주기적 지출 제한
- **ERC-1271** — 온체인 서명 검증
- **ERC-721 / ERC-1155** — NFT 수신 지원

## Architecture

```
┌─────────────────────────────────────────────┐
│                EntryPoint v0.8              │
│         (eth-infinitism singleton)          │
└──────┬──────────────────────┬───────────────┘
       │                      │
       ▼                      ▼
┌──────────────┐    ┌─────────────────┐
│  AAWallet    │    │   AAPaymaster   │
│  (ERC1967    │    │   (Verifying)   │
│   Proxy)     │    └─────────────────┘
├──────────────┤
│ AccountERC7579│
│ SignerECDSA  │
│ UUPS         │
├──────────────┤
│  Modules     │
│ ┌──────────┐ │
│ │ Social   │ │
│ │ Recovery │ │
│ ├──────────┤ │
│ │ Spend    │ │
│ │ Limit    │ │
│ └──────────┘ │
└──────────────┘
       ▲
       │
┌──────────────┐
│AAWalletFactory│
│  (CREATE2)   │
└──────────────┘
```

## Contracts

### AAWallet (`src/AAWallet.sol`)

메인 스마트 계정 컨트랙트입니다.

| 상속 | 역할 |
|------|------|
| `AccountERC7579` | ERC-4337 + ERC-7579 계정 로직 |
| `SignerECDSA` | ECDSA 서명 검증 |
| `UUPSUpgradeable` | 프록시 업그레이드 |
| `ERC721Holder` / `ERC1155Holder` | NFT 수신 |

**검증 흐름:**
1. UserOp의 nonce key에 모듈 주소가 인코딩되어 있으면 → 해당 모듈이 검증
2. 그렇지 않으면 → `SignerECDSA`의 네이티브 ECDSA 검증

### AAWalletFactory (`src/AAWalletFactory.sol`)

CREATE2를 통한 결정적 프록시 배포 팩토리입니다.

- `createAccount(address owner, uint256 salt)` — 월렛 프록시 배포 (멱등)
- `getAddress(address owner, uint256 salt)` — 배포 전 주소 계산
- Salt에 owner를 바인딩하여 프론트러닝 방지

### AAPaymaster (`src/AAPaymaster.sol`)

EIP-712 서명 기반 Verifying Paymaster입니다.

**paymasterAndData 레이아웃** (EntryPoint가 처리하는 52바이트 이후):

| 오프셋 | 크기 | 필드 |
|--------|------|------|
| 0:6 | 6 bytes | `validUntil` (uint48, 0 = 무제한) |
| 6:12 | 6 bytes | `validAfter` (uint48, 0 = 즉시) |
| 12: | 65 bytes | ECDSA 서명 (r + s + v) |

**사용 흐름:**
1. 오프체인 서비스가 `getHash(userOp, validUntil, validAfter)`로 EIP-712 해시를 계산
2. `verifyingSigner` 키로 서명
3. 서명을 `paymasterAndData`에 포함하여 UserOp 제출
4. 온체인에서 서명을 복구하여 `verifyingSigner`와 비교

### SocialRecoveryModule (`src/modules/SocialRecoveryModule.sol`)

M-of-N 가디언 기반 계정 복구 모듈입니다 (ERC-7579 Validator).

**복구 흐름:**
1. 가디언이 `initiateRecovery(account, newOwner)` 호출 → 복구 요청 생성 + 1차 승인
2. 다른 가디언들이 `confirmRecovery(account, nonce)` 호출 → 추가 승인
3. 임계값 충족 시 `getRecoveryCalldata(account, nonce)` 호출 → 오너 변경 calldata 반환
4. 해당 calldata를 UserOp 또는 직접 실행으로 계정에 제출

### SpendLimitModule (`src/modules/SpendLimitModule.sol`)

토큰별 주기적 지출 한도 모듈입니다 (ERC-7579 Validator).

- 토큰별(ETH + ERC-20) 지출 한도와 리셋 주기 설정
- 리셋 주기가 만료되면 사용량 자동 초기화
- 한도 내 UserOp만 검증 통과, 초과 시 revert
- 별도의 signer 설정 → 일상 거래용 제한된 키로 활용 가능

## Dependencies

| 패키지 | 용도 |
|--------|------|
| [openzeppelin-contracts](https://github.com/OpenZeppelin/openzeppelin-contracts) v5.5 | Account, ERC7579, UUPS, ECDSA, EIP712 |
| [openzeppelin-contracts-upgradeable](https://github.com/OpenZeppelin/openzeppelin-contracts-upgradeable) v5.5 | Upgradeable 베이스 |
| [openzeppelin-community-contracts](https://github.com/OpenZeppelin/openzeppelin-community-contracts) | SignerECDSA, ERC7579 모듈 인터페이스 |
| [account-abstraction](https://github.com/eth-infinitism/account-abstraction) v0.8.0 | EntryPoint, SenderCreator |
| [forge-std](https://github.com/foundry-rs/forge-std) | 테스트 프레임워크 |

## Getting Started

### 사전 요구사항

- [Foundry](https://book.getfoundry.sh/getting-started/installation)

### 설치

```bash
git clone <repository-url>
cd aa_wallet
forge install
```

### 빌드

```bash
forge build
```

### 테스트

```bash
# 전체 테스트 실행
forge test

# 상세 출력
forge test -vvv

# 특정 테스트 파일
forge test --match-path test/AAWallet.t.sol

# 특정 테스트 함수
forge test --match-test test_validateUserOp_validSignature
```

### 가스 리포트

```bash
forge snapshot
```

## Deployment

### 환경 변수

```bash
# 필수
export PRIVATE_KEY=<deployer-private-key>
export RPC_URL=<rpc-endpoint>

# 페이마스터 배포 시 필수
export VERIFYING_SIGNER=<paymaster-signer-address>
export PAYMASTER_OWNER=<paymaster-admin-address>
```

### 월렛 팩토리 배포

```bash
forge script script/Deploy.s.sol:Deploy \
  --rpc-url $RPC_URL \
  --private-key $PRIVATE_KEY \
  --broadcast --verify
```

| 환경 변수 | 기본값 | 설명 |
|-----------|--------|------|
| `ENTRYPOINT` | `0x4337084D9E255Ff0702461CF8895CE9E3b5Ff108` | EntryPoint 주소 |

### 페이마스터 배포

```bash
forge script script/DeployPaymaster.s.sol:DeployPaymaster \
  --rpc-url $RPC_URL \
  --private-key $PRIVATE_KEY \
  --broadcast --verify
```

| 환경 변수 | 기본값 | 설명 |
|-----------|--------|------|
| `VERIFYING_SIGNER` | (필수) | 가스 스폰서링 서명 키 주소 |
| `PAYMASTER_OWNER` | (필수) | 페이마스터 관리자 주소 |
| `ENTRYPOINT` | canonical v0.8 | EntryPoint 주소 |
| `DEPOSIT_AMOUNT` | `0` | 초기 예치금 (wei) |
| `STAKE_AMOUNT` | `0` | 초기 스테이크 (wei) |
| `UNSTAKE_DELAY` | `86400` | 언스테이크 지연 (초) |

## Usage Examples

### 월렛 생성

```solidity
AAWalletFactory factory = AAWalletFactory(factoryAddress);

// 카운터팩추얼 주소 계산
address predicted = factory.getAddress(ownerAddress, salt);

// 월렛 배포
address wallet = factory.createAccount(ownerAddress, salt);
assert(wallet == predicted);
```

### 모듈 설치 (ERC-7579)

```solidity
// Social Recovery 모듈 설치
address[] memory guardians = new address[](3);
guardians[0] = guardian1;
guardians[1] = guardian2;
guardians[2] = guardian3;
uint256 threshold = 2;

bytes memory installData = abi.encode(guardians, threshold);
// UserOp를 통해 wallet.installModule(1, socialRecoveryModule, installData) 실행
```

```solidity
// Spend Limit 모듈 설치
address[] memory tokens = new address[](1);
tokens[0] = address(0); // ETH
uint256[] memory limits = new uint256[](1);
limits[0] = 1 ether;
uint48[] memory periods = new uint48[](1);
periods[0] = 1 days;

bytes memory installData = abi.encode(limitedSigner, tokens, limits, periods);
// UserOp를 통해 wallet.installModule(1, spendLimitModule, installData) 실행
```

### 모듈 논스 인코딩

ERC-7579 모듈을 통해 UserOp를 검증하려면, 모듈 주소를 nonce key에 인코딩합니다:

```solidity
uint256 nonce = uint256(uint160(moduleAddress)) << 96;
// 이 nonce로 UserOp를 생성하면 해당 모듈이 validateUserOp를 처리
```

## Project Structure

```
aa_wallet/
├── src/
│   ├── AAWallet.sol              # 메인 스마트 계정
│   ├── AAWalletFactory.sol       # CREATE2 팩토리
│   ├── AAPaymaster.sol           # Verifying 페이마스터
│   └── modules/
│       ├── SocialRecoveryModule.sol   # 가디언 복구 모듈
│       └── SpendLimitModule.sol       # 지출 한도 모듈
├── test/
│   ├── AAWallet.t.sol
│   ├── AAWalletFactory.t.sol
│   ├── AAPaymaster.t.sol
│   ├── modules/
│   │   ├── SocialRecoveryModule.t.sol
│   │   └── SpendLimitModule.t.sol
│   └── helpers/
│       ├── UserOpHelper.sol          # UserOp 빌드/서명 헬퍼
│       └── EntryPointArtifact.sol    # EntryPoint 배포 헬퍼
├── script/
│   ├── Deploy.s.sol              # 팩토리 배포 스크립트
│   └── DeployPaymaster.s.sol     # 페이마스터 배포 스크립트
├── foundry.toml
└── README.md
```

## Build Configuration

- **Solidity**: 0.8.28
- **EVM**: Cancun
- **Optimizer**: 200 runs, `via_ir` 활성화 (깊은 상속 체인으로 인한 stack too deep 방지)
- **Supported Networks**: Mainnet, Sepolia, Base Sepolia (`foundry.toml` RPC 엔드포인트 참조)

## Security Considerations

- **`_disableInitializers()`**: 구현체(implementation) 컨트랙트의 직접 초기화 방지
- **Owner-bound salt**: CREATE2 salt에 owner를 바인딩하여 프론트러닝 방지
- **`onlyEntryPointOrSelf`**: 업그레이드 및 모듈 설치에 대한 접근 제어
- **EIP-712 도메인 분리**: 페이마스터 서명의 체인 간 리플레이 방지
- **`SIG_VALIDATION_FAILED` 반환**: 무효 서명 시 revert 대신 반환값 사용 (번들러 호환)

## License

MIT
