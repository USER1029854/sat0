// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {SatoToken} from "./SatoToken.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";

contract SatoFaucet {
    SatoToken public immutable SATO;
    uint256 public immutable AMOUNT_PER_CLAIM;
    address public immutable SIGNER;
    bytes32 public immutable DOMAIN_SEPARATOR;
    bytes32 public constant CLAIM_TYPEHASH = keccak256("Claim(address recipient,uint256 deadline)");

    mapping(address => bool) public claimed;
    uint256 public claimCount;

    error AlreadyClaimed();
    error InvalidSignature();
    error SignatureExpired();
    error FaucetEmpty();

    event Claimed(address indexed recipient, uint256 amount);

    constructor(SatoToken sato, uint256 amountPerClaim, address signer) {
        SATO = sato;
        AMOUNT_PER_CLAIM = amountPerClaim;
        SIGNER = signer;
        DOMAIN_SEPARATOR = keccak256(abi.encode(
            keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
            keccak256("SatoFaucet"),
            keccak256("1"),
            block.chainid,
            address(this)
        ));
    }

    function claim(uint256 deadline, bytes calldata signature) external {
        if (block.timestamp > deadline) revert SignatureExpired();
        if (claimed[msg.sender]) revert AlreadyClaimed();
        if (SATO.balanceOf(address(this)) < AMOUNT_PER_CLAIM) revert FaucetEmpty();
        bytes32 structHash = keccak256(abi.encode(CLAIM_TYPEHASH, msg.sender, deadline));
        bytes32 digest = keccak256(abi.encodePacked(bytes2(0x1901), DOMAIN_SEPARATOR, structHash));
        if (ECDSA.recover(digest, signature) != SIGNER) revert InvalidSignature();
        claimed[msg.sender] = true;
        unchecked { ++claimCount; }
        SATO.transfer(msg.sender, AMOUNT_PER_CLAIM);
        emit Claimed(msg.sender, AMOUNT_PER_CLAIM);
    }

    function remainingClaims() external view returns (uint256) {
        return SATO.balanceOf(address(this)) / AMOUNT_PER_CLAIM;
    }
}
