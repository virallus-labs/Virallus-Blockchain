// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.13;

import {Script} from "forge-std/Script.sol";
import {VirusCollection} from "../src/VirusCollection.sol";

contract CounterScript is Script {
    VirusCollection public virusCollection;
}
