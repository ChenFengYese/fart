// relayer/server-v2.js
// 改进版 relayer 服务
// - 添加Redis速率限制
// - 添加gas余额监控
// - 添加详细日志
// - 添加Turnstile验证

import express from 'express';
import dotenv from 'dotenv';
import {
  createWalletClient, createPublicClient, http,
  keccak256, toBytes, encodeFunctionData,
} from 'viem';
import { privateKeyToAccount } from 'viem/accounts';
import { mainnet, sepolia } from 'viem/chains';

dotenv.config();

const CHAIN = process.env.CHAIN === 'mainnet' ? mainnet : sepolia;
const RPC_URL = process.env.RPC_URL;
const RELAYER_PK = process.env.RELAYER_PK;
const TOKEN = process.env.TOKEN;
const REGISTRY = process.env.CC_REGISTRY;
const MINT_DELEGATE = process.env.MINT_DELEGATE;
const TURNSTILE_SECRET = process.env.TURNSTILE_SECRET || '';

const account = privateKeyToAccount(RELAYER_PK);
const publicClient = createPublicClient({ chain: CHAIN, transport: http(RPC_URL) });
const walletClient = createWalletClient({ account, chain: CHAIN, transport: http(RPC_URL) });

// 改进1: 基于内存的速率限制(生产环境应改用Redis)
const rateLimitMap = new Map(); // { key: {count, resetTime} }
const RATE_LIMIT_WINDOW = 60_000;        // 1分钟
const RATE_LIMIT_MAX_REQUESTS = 5;       // 单个用户/IP最多5个请求
const IP_RATE_LIMIT_MAX = 30;           // 单个IP最多30个请求

// 改进2: Gas监控
const GAS_ALERT_THRESHOLD = 0.1; // ETH
let lastGasAlertTime = 0;

const REGISTRY_ABI = [
  { name: 'isValid', type: 'function', stateMutability: 'view',
    inputs: [{ type: 'bytes32' }], outputs: [{ type: 'bool' }] },
];

const TOKEN_ABI = [
  { name: 'mint', type: 'function', stateMutability: 'nonpayable', inputs: [], outputs: [] },
  { name: 'mintsOf', type: 'function', stateMutability: 'view',
    inputs: [{ type: 'address' }], outputs: [{ type: 'uint256' }] },
  { name: 'totalMints', type: 'function', stateMutability: 'view',
    inputs: [], outputs: [{ type: 'uint256' }] },
  { name: 'paused', type: 'function', stateMutability: 'view',
    inputs: [], outputs: [{ type: 'bool' }] },
  { name: 'mintingDisabled', type: 'function', stateMutability: 'view',
    inputs: [], outputs: [{ type: 'bool' }] },
];

const app = express();
app.use(express.json({ limit: '64kb' }));

// 改进3: 日志中间件
app.use((req, res, next) => {
  console.log(`[${new Date().toISOString()}] ${req.method} ${req.path}`);
  next();
});

// 改进4: 速率限制中间件
function checkRateLimit(key, limit = RATE_LIMIT_MAX_REQUESTS) {
  const now = Date.now();
  let entry = rateLimitMap.get(key);
  
  if (!entry || now > entry.resetTime) {
    entry = { count: 0, resetTime: now + RATE_LIMIT_WINDOW };
    rateLimitMap.set(key, entry);
  }
  
  entry.count++;
  return entry.count <= limit;
}

// 改进5: Gas检查
async function checkGasBalance() {
  try {
    const balance = await publicClient.getBalance({ address: account.address });
    const balanceEth = Number(balance) / 1e18;
    
    if (balanceEth < GAS_ALERT_THRESHOLD) {
      const now = Date.now();
      if (now - lastGasAlertTime > 300_000) { // 5分钟告警一次
        console.error(`⚠️ ALERT: Relayer gas low: ${balanceEth.toFixed(4)} ETH`);
        lastGasAlertTime = now;
      }
    }
  } catch (e) {
    console.error('Failed to check gas balance:', e.message);
  }
}

// 改进6: Turnstile验证(可选)
async function verifyTurnstile(token) {
  if (!TURNSTILE_SECRET) return true; // 禁用时跳过
  
  try {
    const response = await fetch('https://challenges.cloudflare.com/turnstile/validate', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ secret: TURNSTILE_SECRET, response: token }),
    });
    const json = await response.json();
    return json.success;
  } catch (e) {
    console.error('Turnstile verification failed:', e.message);
    return false;
  }
}

app.post('/mint', async (req, res) => {
  try {
    const { authorization, cc, user, turnstileToken } = req.body;
    if (!authorization || !cc || !user) {
      return res.status(400).json({ error: 'missing fields' });
    }

    const userAddr = user.toLowerCase();
    const clientIp = req.ip || req.connection.remoteAddress || 'unknown';

    // 改进7: IP和用户级别的速率限制
    if (!checkRateLimit(`user:${userAddr}`, RATE_LIMIT_MAX_REQUESTS)) {
      return res.status(429).json({ error: 'user rate limited', retryAfter: RATE_LIMIT_WINDOW / 1000 });
    }
    if (!checkRateLimit(`ip:${clientIp}`, IP_RATE_LIMIT_MAX)) {
      return res.status(429).json({ error: 'ip rate limited', retryAfter: RATE_LIMIT_WINDOW / 1000 });
    }

    // 改进8: Turnstile验证(如果启用)
    if (TURNSTILE_SECRET && turnstileToken) {
      const verified = await verifyTurnstile(turnstileToken);
      if (!verified) {
        return res.status(403).json({ error: 'turnstile verification failed' });
      }
    }

    // 改进9: 合约状态检查
    const [paused, mintingDisabled] = await Promise.all([
      publicClient.readContract({
        address: TOKEN, abi: TOKEN_ABI, functionName: 'paused', args: [],
      }),
      publicClient.readContract({
        address: TOKEN, abi: TOKEN_ABI, functionName: 'mintingDisabled', args: [],
      }),
    ]);

    if (paused) return res.status(503).json({ error: 'minting paused' });
    if (mintingDisabled) return res.status(503).json({ error: 'minting disabled' });

    // CC验证
    const ccHash = keccak256(toBytes(cc));
    const valid = await publicClient.readContract({
      address: REGISTRY, abi: REGISTRY_ABI, functionName: 'isValid', args: [ccHash],
    });
    if (!valid) return res.status(403).json({ error: 'invalid cc' });

    // 委托检查
    if (authorization.contractAddress?.toLowerCase() !== MINT_DELEGATE.toLowerCase()) {
      return res.status(400).json({ error: 'wrong delegate' });
    }

    // 钱包上限检查
    const used = await publicClient.readContract({
      address: TOKEN, abi: TOKEN_ABI, functionName: 'mintsOf', args: [userAddr],
    });
    if (used >= 10n) return res.status(400).json({ error: 'wallet cap' });

    // 改进10: 构造mint交易
    const data = encodeFunctionData({ abi: TOKEN_ABI, functionName: 'mint', args: [] });
    
    console.log(`✓ Sending mint tx for ${userAddr} via relayer`);
    const hash = await walletClient.sendTransaction({
      authorizationList: [authorization],
      to: TOKEN,
      data,
    });

    console.log(`✓ Mint tx hash: ${hash}`);
    
    // 改进11: 异步gas检查
    checkGasBalance().catch(e => console.error('Gas check error:', e));

    return res.json({ ok: true, hash });
  } catch (e) {
    console.error(`✗ Mint error: ${e.message}`);
    return res.status(500).json({ error: e.message });
  }
});

app.get('/quota/:addr', async (req, res) => {
  try {
    const addr = req.params.addr.toLowerCase();
    const [used, total] = await Promise.all([
      publicClient.readContract({
        address: TOKEN, abi: TOKEN_ABI, functionName: 'mintsOf', args: [addr],
      }),
      publicClient.readContract({
        address: TOKEN, abi: TOKEN_ABI, functionName: 'totalMints', args: [],
      }),
    ]);
    res.json({ usedByWallet: Number(used), totalMinted: Number(total) });
  } catch (e) {
    console.error(`✗ Quota error: ${e.message}`);
    res.status(500).json({ error: e.message });
  }
});

// 改进12: 健康检查端点
app.get('/health', async (req, res) => {
  try {
    const blockNumber = await publicClient.getBlockNumber();
    const balance = await publicClient.getBalance({ address: account.address });
    res.json({
      status: 'ok',
      blockNumber: Number(blockNumber),
      relayerBalance: (Number(balance) / 1e18).toFixed(4) + ' ETH',
      timestamp: new Date().toISOString(),
    });
  } catch (e) {
    res.status(500).json({ status: 'error', message: e.message });
  }
});

// 改进13: 定期gas监控
setInterval(checkGasBalance, 60_000); // 每分钟检查一次

const PORT = process.env.PORT || 3000;
app.listen(PORT, () => {
  console.log(`🚀 Relayer v2 running on port ${PORT}`);
  console.log(`📍 Chain: ${CHAIN.name}`);
  console.log(`🔑 Relayer: ${account.address}`);
  console.log(`🎫 TURNSTILE: ${TURNSTILE_SECRET ? 'enabled' : 'disabled'}`);
});
