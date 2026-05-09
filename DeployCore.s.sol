// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Script.sol";
import {CCRegistry} from "../src/CCRegistry.sol";
import {MintDelegate} from "../src/MintDelegate.sol";
import {MyToken} from "../src/MyToken.sol";

contract DeployCore is Script {
    function run() external {
        address relayer = vm.envAddress("RELAYER");
        address team    = vm.envAddress("TEAM");
        address lpSeed  = vm.envAddress("LP_SEED");

        vm.startBroadcast();
        CCRegistry registry = new CCRegistry();
        MintDelegate delegate = new MintDelegate();
        MyToken token = new MyToken(address(delegate), relayer, team, lpSeed);
        vm.stopBroadcast();

        console.log("CCRegistry  :", address(registry));
        console.log("MintDelegate:", address(delegate));
        console.log("MyToken     :", address(token));
    }
}
