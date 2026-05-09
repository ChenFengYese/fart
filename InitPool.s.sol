// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Script.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Currency} from "v4-core/src/types/Currency.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {LPFeeLibrary} from "v4-core/src/libraries/LPFeeLibrary.sol";

contract InitPool is Script {
    function run() external {
        address poolManager = vm.envAddress("POOL_MANAGER");
        address token       = vm.envAddress("TOKEN");
        address weth        = vm.envAddress("WETH");
        address hook        = vm.envAddress("HOOK");

        (address c0, address c1) = token < weth ? (token, weth) : (weth, token);

        // 用动态费(LPFeeLibrary.DYNAMIC_FEE_FLAG = 0x800000)
        // 实际每笔 swap 的 fee 由 hook 在 beforeSwap 返回(我们恒定返回 3000)
        uint24 fee = LPFeeLibrary.DYNAMIC_FEE_FLAG;

        PoolKey memory key = PoolKey({
            currency0: Currency.wrap(c0),
            currency1: Currency.wrap(c1),
            fee: fee,
            tickSpacing: 60,
            hooks: IHooks(hook)
        });

        uint160 startSqrtPriceX96 = uint160(vm.envUint("START_SQRT_PRICE_X96"));

        vm.broadcast();
        IPoolManager(poolManager).initialize(key, startSqrtPriceX96);

        console.log("Pool initialized");
        console.log("c0:", c0);
        console.log("c1:", c1);
    }
}
