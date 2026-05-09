// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Script.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {HookMiner} from "v4-periphery/src/utils/HookMiner.sol";
import {CCDiscountHook} from "../src/CCDiscountHook.sol";
import {FeeClaimer, ICCDiscountHook} from "../src/FeeClaimer.sol";

contract DeployHook is Script {
    address constant CREATE2_DEPLOYER = 0x4e59b44847b379578588920ca78fbf26c0b4956c;

    function run() external {
        address poolManager = vm.envAddress("POOL_MANAGER");
        address registry    = vm.envAddress("CC_REGISTRY");
        address treasury    = vm.envAddress("TREASURY");

        // 需要的 flags: BEFORE_SWAP_FLAG (1<<7) | BEFORE_SWAP_RETURNS_DELTA_FLAG (1<<3)
        uint160 flags = uint160(
            Hooks.BEFORE_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
        );

        bytes memory ctorArgs = abi.encode(IPoolManager(poolManager), registry, treasury);

        (address hookAddr, bytes32 salt) = HookMiner.find(
            CREATE2_DEPLOYER,
            flags,
            type(CCDiscountHook).creationCode,
            ctorArgs
        );

        console.log("Mined hook addr:", hookAddr);
        console.logBytes32(salt);

        vm.startBroadcast();

        CCDiscountHook hook = new CCDiscountHook{salt: salt}(
            IPoolManager(poolManager), registry, treasury
        );
        require(address(hook) == hookAddr, "addr mismatch");

        FeeClaimer claimer = new FeeClaimer(IPoolManager(poolManager), ICCDiscountHook(address(hook)));
        hook.setClaimer(address(claimer));

        vm.stopBroadcast();

        console.log("Hook       :", address(hook));
        console.log("FeeClaimer :", address(claimer));
    }
}
