// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {RoutrToken} from "../../src/RoutrToken.sol";

/// @notice Deploys the token and pays its supply out in one call, as a launch does in one transaction.
contract OneCallLaunch {
    function launch(address distributor, address pool, address requester, uint256 poolBps)
        external
        returns (RoutrToken token)
    {
        token = new RoutrToken();
        uint256 supply = token.totalSupply();
        uint256 swarm = supply / 10;
        uint256 seed = supply * poolBps / 10_000;
        require(token.transfer(distributor, swarm), "swarm share");
        require(token.transfer(pool, seed), "seed");
        require(token.transfer(requester, supply - swarm - seed), "remainder");
    }
}
