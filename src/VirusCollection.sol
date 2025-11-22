// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import "solmate/tokens/ERC721.sol";
import "openzeppelin-contracts/contracts/utils/Strings.sol";

contract VirusCollection is ERC721
{
    uint256 public currenTokenId;

    constructor (string memory _name, string memory _symbol) ERC721(_name, _symbol){}

    function mintTo (address recipient) public payable returns(uint256)
    {
        uint256 newTokenId = currenTokenId++;
        _safeMint(recipient, newTokenId);
        return newTokenId;
    }

    function tokenURI (uint256 id) public view virtual override returns(string memory)
    {
        return Strings.toString(id);
    }

    function OWNOF (uint256 id) public view returns(address)
    {
        return ownerOf(id);
    }
}