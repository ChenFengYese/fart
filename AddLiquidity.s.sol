// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Script.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Currency} from "v4-core/src/types/Currency.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {Actions} from "v4-periphery/src/libraries/Actions.sol";
import {IPositionManager} from "v4-periphery/src/interfaces/IPositionManager.sol";
import {IAllowanceTransfer} from "permit2/src/interfaces/IAllowanceTransfer.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {LPFeeLibrary} from "v4-core/src/libraries/LPFeeLibrary.sol";

/// 任何人都可以调,加流动性是开放的
contract AddLiquidity is Script {
    function run() external {
        address positionManager = vm.envAddress("POSITION_MANAGER");
        address permit2         = vm.envAddress("PERMIT2");
        address token           = vm.envAddress("TOKEN");
        address weth            = vm.envAddress("WETH");
        address hook            = vm.envAddress("HOOK");
        address recipient       = vm.envAddress("LP_RECIPIENT");

        uint256 tokenAmount = vm.envUint("TOKEN_AMOUNT");
        uint256 wethAmount  = vm.envUint("WETH_AMOUNT");
        int24 tickLower     = int24(vm.envInt("TICK_LOWER"));
        int24 tickUpper     = int24(vm.envInt("TICK_UPPER"));
        uint128 liquidity   = uint128(vm.envUint("LIQUIDITY"));

        (address c0, address c1) = token < weth ? (token, weth) : (weth, token);
        PoolKey memory key = PoolKey({
            currency0: Currency.wrap(c0),
            currency1: Currency.wrap(c1),
            fee: LPFeeLibrary.DYNAMIC_FEE_FLAG,
            tickSpacing: 60,
            hooks: IHooks(hook)
        });

        vm.startBroadcast();

        IERC20(token).approve(permit2, type(uint256).max);
        IERC20(weth).approve(permit2, type(uint256).max);
        IAllowanceTransfer(permit2).approve(token, positionManager, type(uint160).max, type(uint48).max);
        IAllowanceTransfer(permit2).approve(weth, positionManager, type(uint160).max, type(uint48).max);

        bytes memory actions = abi.encodePacked(
            uint8(Actions.MINT_POSITION),
            uint8(Actions.SETTLE_PAIR)
        );

        bytes[] memory params = new bytes[](2);
        params[0] = abi.encode(
            key, tickLower, tickUpper, liquidity,
            tokenAmount, wethAmount, recipient, bytes("")
        );
        params[1] = abi.encode(key.currency0, key.currency1);

        IPositionManager(positionManager).modifyLiquidities(
            abi.encode(actions, params),
            block.timestamp + 600
        );

        vm.stopBroadcast();
    }
}
