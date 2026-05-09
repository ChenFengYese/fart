// relayer/server.js
// 用户 POST /mint with { authorization, cc, user }
// 服务器: 验 CC 有效 → 用 RELAYER 签 type-0x04 交易广播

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

const account = privateKeyToAccount(RELAYER_PK);
const publicClient = createPublicClient({ chain: CHAIN, transport: http(RPC_URL) });
const walletClient = createWalletClient({ account, chain: CHAIN, transport: http(RPC_URL) });

const seenAuthorizers = new Map();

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
];

const app = express();
app.use(express.json({ limit: '64kb' }));

app.post('/mint', async (req, res) => {
  try {
    const { authorization, cc, user } = req.body;
    if (!authorization || !cc || !user) {
      return res.status(400).json({ error: 'missing fields' });
    }

    const ccHash = keccak256(toBytes(cc));
    const valid = await publicClient.readContract({
      address: REGISTRY, abi: REGISTRY_ABI, functionName: 'isValid', args: [ccHash],
    });
    if (!valid) return res.status(403).json({ error: 'invalid cc' });

    const now = Date.now();
    const last = seenAuthorizers.get(user.toLowerCase()) || 0;
    if (now - last < 60_000) return res.status(429).json({ error: 'rate limited' });
    seenAuthorizers.set(user.toLowerCase(), now);

    if (authorization.contractAddress?.toLowerCase() !== MINT_DELEGATE.toLowerCase()) {
      return res.status(400).json({ error: 'wrong delegate' });
    }

    const used = await publicClient.readContract({
      address: TOKEN, abi: TOKEN_ABI, functionName: 'mintsOf', args: [user],
    });
    if (used >= 10n) return res.status(400).json({ error: 'wallet cap' });

    const data = encodeFunctionData({ abi: TOKEN_ABI, functionName: 'mint', args: [] });
    const hash = await walletClient.sendTransaction({
      authorizationList: [authorization],
      to: TOKEN,
      data,
    });

    return res.json({ ok: true, hash });
  } catch (e) {
    console.error(e);
    return res.status(500).json({ error: e.message });
  }
});

app.get('/quota/:addr', async (req, res) => {
  const used = await publicClient.readContract({
    address: TOKEN, abi: TOKEN_ABI, functionName: 'mintsOf', args: [req.params.addr],
  });
  const total = await publicClient.readContract({
    address: TOKEN, abi: TOKEN_ABI, functionName: 'totalMints', args: [],
  });
  res.json({ usedByWallet: Number(used), totalMinted: Number(total) });
});

const PORT = process.env.PORT || 3000;
app.listen(PORT, () => console.log(`relayer on :${PORT}`));
