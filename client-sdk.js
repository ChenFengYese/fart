// relayer/client-sdk.js
// 前端用:
//   - signAndMint: 用户签 7702 authorization,提交给 relayer
//   - encodeHookData: swap 时编码 cc 为 hookData
//
// npm i viem

import {
  createWalletClient, custom,
  keccak256, toBytes, encodeAbiParameters,
} from 'viem';
import { mainnet } from 'viem/chains';

// MINT
export async function signAndMint({ provider, userAddr, cc, mintDelegate, relayerUrl }) {
  const walletClient = createWalletClient({
    account: userAddr, chain: mainnet, transport: custom(provider),
  });

  const authorization = await walletClient.signAuthorization({
    contractAddress: mintDelegate,
    executor: 'self',
  });

  const r = await fetch(`${relayerUrl}/mint`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ authorization, cc, user: userAddr }),
  });
  if (!r.ok) throw new Error(`mint failed: ${(await r.json()).error}`);
  return r.json();
}

// SWAP - 把 cc 编码进 hookData
// 没 CC 就传 "0x"(空)或空 bytes32,hook 会按 5% 收
export function encodeHookData(cc) {
  if (!cc) return '0x';
  const ccHash = keccak256(toBytes(cc));
  return encodeAbiParameters([{ type: 'bytes32' }], [ccHash]);
}

// Universal Router V4_SWAP 调用结构示意:
// commands = "0x10" (V4_SWAP)
// inputs[0] = abi.encode(actions, [SwapExactInSingleParams + hookData, settle, take])
// 详见 v4-periphery 文档
