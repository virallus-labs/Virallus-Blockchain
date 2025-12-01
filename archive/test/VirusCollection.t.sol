// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import {Test} from "forge-std/Test.sol";
import {VirusCollection} from "../src/VirusCollection.sol";

contract VirusCollectionTest is Test {
    // using stdStorage for StdStorage;
    VirusCollection private virusCollection;
    address public CONTRACT_ADDRESS;
    address public RECIPIENT_ADDRESS;
    uint256 public VALUE;

    function setUp () public {
        virusCollection = new VirusCollection("VirusCollection", "VRC");
        CONTRACT_ADDRESS = address(virusCollection);
        RECIPIENT_ADDRESS = address(1);
        VALUE = 1 ether;
    }

    function testMintTo () public 
    {
        virusCollection.mintTo{value : VALUE}(RECIPIENT_ADDRESS);
    }
}
