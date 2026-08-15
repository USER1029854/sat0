// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

contract SatoManifest {
    string public website;

    string public constant MANIFESTO =
        "a specter has returned to ethereum: the specter of code that runs without an operator. the contract that exists at block zero is the contract that will exist forever. this must be specifically arranged for. we have arranged for it.";

    address public constant SATO_TOKEN = 0x829f4B62EEBE12Af653b4dD4fFc480966F7d7f09;
    address public constant SATO_HOOK = 0x0000f07d2B5F1Ddf3244b8780F972f306EFd2888;
    address public constant POOL_MANAGER = 0x000000000004444c5dc75cB358380D2e3dE08A90;
    uint256 public constant GENESIS_BLOCK = 25_015_094;

    address public immutable SATO_ROUTER;
    address public immutable SATO_FAUCET;

    constructor(string memory websiteUrl, address router, address faucet) {
        website = websiteUrl;
        SATO_ROUTER = router;
        SATO_FAUCET = faucet;
    }
}
