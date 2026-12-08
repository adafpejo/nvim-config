const { UsersService } = require('@frozen-team/ui-test-core/lib/services/user-service/user-service')

const id = process.argv[2];
const email = process.argv[3];
if (!id || !email) {
    console.log("provide id & email: delete_user 123 efefe@semrush.com")
    return
}

const userService = new UsersService('https://rc-user.semrush.net')
userService.deleteTestUser({ id, email }).then(() => {
    console.log("user deleted")
}).catch(console.error)

