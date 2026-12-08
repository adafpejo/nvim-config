#!/usr/bin/env node

const { UsersService } = require('@frozen-team/ui-test-core/lib/services/user-service/user-service')
const { getRandomAlphaNumString } = require('@frozen-team/ui-test-core/lib/utils/stringUtils')

const userService = new UsersService('https://rc-user.semrush.net')
userService.createTestUser({
    email: `frozen_team_auto_${getRandomAlphaNumString(20)}@semrush.com`
})
.then((user) => {
console.log(user)
console.log(null, `https://rc-admin.semrush.net/users/login/${user.id}.html`)
})
.catch(console.error)

