# CC Discount Token

CC 持有者享受**手续费折扣**的双轨费率设计。

## 核心设计

- **Mint 阶段**:仿 Dogeshit 的 7702+relayer。CC 校验在链下做,链上只确认 `tx.origin == RELAYER` 和 7702 委托哈希匹配。
- **Swap 阶段**:**任何人都能交易**,聚合器 / Uniswap 官方前端照样进。
  - 带有效 CC → 总费 1%(0.3% 池子费 + 0.7% hook 附加)
  - 无 CC / 无效 CC → 总费 5%(0.3% 池子费 + 4.7% hook 附加)
- **Hook 费分账**:有 CC 时 50% 给 referrer + 50% 给 TREASURY;无 CC 时 100% TREASURY。
- **加流动性开放**:任何人都能加,LP 完全自由。

## 用户体验

- ✅ 无 CC 用户能买能卖,只是费率高
- ✅ 1inch / odos / Uniswap 官方网站都能交易
- ✅ DEX Screener / GMGN 一键买卖正常工作
- ✅ MEV 机器人也能进(它们就当 5% 高费池),你顺便从它们身上赚 4%
- ✅ CC 持有者真实折扣 4%,有动力推广

## 架构

```
CCRegistry              ← owner 增删 CC,链上存哈希
   ↑                ↑
MyToken         CCDiscountHook
(7702+relayer    (beforeSwap 切费,记账)
 mint 闸)             ↓
                  FeeClaimer
                  (referrer/treasury 提取)
```

## 文件

```
src/
  CCRegistry.sol         # CC 注册表
  MintDelegate.sol       # 7702 标签合约
  MyToken.sol            # ERC20 + 7702+relayer mint
  CCDiscountHook.sol     # 双轨费 hook
  FeeClaimer.sol         # unlock callback 提费入口
script/
  DeployCore.s.sol       # 部署 Registry/Delegate/Token
  DeployHook.s.sol       # HookMiner + 部署 hook + claimer + setClaimer
  InitPool.s.sol         # 开池(动态费 + 挂 hook)
  AddLiquidity.s.sol     # 加流动性(任何人可调)
relayer/
  server.js              # Node.js relayer
  client-sdk.js          # 前端 SDK
  package.json
foundry.toml
.env.example
```

## 部署流程

### 0. 装依赖

```bash
forge install OpenZeppelin/openzeppelin-contracts \
              Uniswap/v4-core \
              Uniswap/v4-periphery \
              Uniswap/permit2 \
              foundry-rs/forge-std
```

### 1. 准备 5 个地址

| 角色 | 用途 |
|---|---|
| Deployer | 部署所有合约,部署完冷藏 |
| RELAYER | 链上 EOA,签 mint type-0x04 |
| TEAM | 收 6.9 亿团队份额 |
| LP_SEED | 收 2100 亿 LP 预留(后期加流动性) |
| TREASURY | hook 费的接收地址(可与 TEAM 复用) |

### 2. 部署核心合约

填好 `.env` 的 `RELAYER / TEAM / LP_SEED`,然后:

```bash
forge script script/DeployCore.s.sol --rpc-url $RPC_URL --broadcast --verify
```

记下 `CC_REGISTRY / MINT_DELEGATE / TOKEN` 三个地址回填 `.env`。

### 3. 部署 hook + claimer

填好 `.env` 的 `POOL_MANAGER / TREASURY`,然后:

```bash
forge script script/DeployHook.s.sol --rpc-url $RPC_URL --broadcast --verify
```

HookMiner 会找一个 salt 让 hook 地址低位匹配 `BEFORE_SWAP_FLAG | BEFORE_SWAP_RETURNS_DELTA_FLAG`。
脚本会自动部署 `FeeClaimer` 并调 `hook.setClaimer(claimer)`(只能调一次)。

### 4. 注册 CC

owner 调用 `CCRegistry.registerCC(keccak256("YOUR_CC"), referrerAddr)`,链上只存哈希。
原文 CC 字符串由你链下分发(推特挂码、KOL 发码、邀请系统等)。

### 5. 开池(动态费)

填好 `START_SQRT_PRICE_X96` 后:

```bash
forge script script/InitPool.s.sol --rpc-url $RPC_URL --broadcast
```

注意 fee 用的是 `LPFeeLibrary.DYNAMIC_FEE_FLAG = 0x800000`,实际每笔 swap 的费率由 hook 在 `beforeSwap` 返回(我们让它恒为 0.3%)。

### 6. 加流动性

任何人都能加,LP_SEED 第一个加初始流动性:

```bash
forge script script/AddLiquidity.s.sol --rpc-url $RPC_URL --broadcast
```

### 7. 启动 relayer

```bash
cd relayer
npm install
node server.js
```

### 8. 前端集成

```js
import { signAndMint, encodeHookData } from './client-sdk.js';

// MINT
await signAndMint({
  provider: window.ethereum,
  userAddr: '0x...',
  cc: 'USER_CC_STRING',
  mintDelegate: '0x...',
  relayerUrl: 'https://your-relayer.com',
});

// SWAP - 带 CC,1% 费
const hookData = encodeHookData('USER_CC_STRING');
// 把 hookData 塞进 Universal Router 的 V4_SWAP 命令

// SWAP - 无 CC(其他前端/聚合器),5% 费
// 它们直接传 hookData = "0x" 也能交易,只是费率高
```

## 提取 hook 费

referrer 和 TREASURY 通过 `FeeClaimer` 合约提取:

```solidity
// referrer 提自己的份额
feeClaimer.claimReferrer(currency);

// TREASURY 地址提项目方份额
feeClaimer.claimTreasury(currency);
```

提取的是 ETH(input 是 ETH 时)或 token(input 是 token 时)。卖盘多时 TREASURY 攒的是 token,买盘多时攒的是 ETH。

## 经济模型估算

假设日成交量 100 ETH,其中:
- 50 ETH 来自 CC 用户(50% 比例)
- 50 ETH 来自非 CC(聚合器、机器人、不知情用户)

每日 hook 费收入(按 input 端):
- CC 端:50 × 0.7% = **0.35 ETH**(referrer 0.175 + treasury 0.175)
- 非 CC 端:50 × 4.7% = **2.35 ETH**(全部 treasury)

**项目方每日净收入 ≈ 2.525 ETH**(0.175 + 2.35),CC 推广人合计 0.175 ETH。

CC 用户相对非 CC 用户每笔节省 4%,推广动力足。

## 关键参数(改 `MyToken.sol` / `CCDiscountHook.sol` 常量)

```solidity
// MyToken
MINT_AMOUNT     = 10_000_000 ether;
MAX_TOTAL_MINTS = 21_000;
MAX_PER_WALLET  = 10;
LP_RESERVE      = 210_000_000_000 ether;
TEAM_AMOUNT     = 690_000_000 ether;

// CCDiscountHook
CC_FEE_BPS    = 70;     // 0.7% 附加(总 1%)
NO_CC_FEE_BPS = 470;    // 4.7% 附加(总 5%)
```

想改总费率直接改这两个常量。**注意非 CC 费率别太狠,5%-10% 是软上限,超过 10% 用户会跑光,聚合器路由也会绕过你**。

## 注意事项

1. **`AddLiquidity.s.sol` 里的 PositionManager 调用是按当前 v4-periphery 写的**,Uniswap 仍在迭代,部署前先 `forge test` fork 测试。
2. **HookMiner 在主网算盐可能要几分钟**,提前算好 salt 缓存。
3. **`setClaimer` 只能调一次**,设错了 hook 费提不出来,部署脚本里已自动设。
4. **exactOutput swap 不收 hook 附加费**,只收池子 0.3%。这是为了实现简单;想 exactOutput 也按比例收得改 hook 逻辑(更复杂)。
5. **CC 字符串保管**:链上只存 keccak256,原文由 relayer / 你的后端保管。建议用独立 KMS。

## relayer 生产环境必备

- Cloudflare Turnstile / hCaptcha 防机器人
- IP 限流(同 IP 每分钟最多 N 次)
- CC 一次性 token(每个 CC 用一次就 ban,owner 手动批量发新 CC)
- RELAYER 钱包 gas 余额监控告警
- 日志只记 `keccak256(cc)`,不记原文
